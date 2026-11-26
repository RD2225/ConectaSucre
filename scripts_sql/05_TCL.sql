-- =====================================================================
-- ConectaSucre — 05_TCL.sql
-- Control de transacciones: COMMIT, ROLLBACK y SAVEPOINT.
-- Requiere: 01_DDL.sql. Todas las tablas son InnoDB (transaccionales).
--
-- IMPORTANTE EN MYSQL WORKBENCH: el TCL 3 provoca un error A PROPÓSITO.
-- Antes de ejecutar el script completo active el botón "Toggle whether
-- execution of SQL script should continue after failed statements"
-- (icono rojo con flecha en la barra del editor), o ejecute el TCL 3
-- sentencia por sentencia con Ctrl+Enter.
-- =====================================================================
USE conectasucre;
SET NAMES utf8mb4;


-- ---------------------------------------------------------------------
-- TCL 1 (BÁSICO) — Asignar un pedido y ponerlo EN_TRANSITO como una
-- sola unidad (todo o nada)
-- ---------------------------------------------------------------------
-- Se eligen automáticamente: un pedido en preparación sin despacho, y un
-- vehículo y un conductor disponibles con capacidad suficiente.
SET @pedido := (SELECT o.order_id FROM orders o
                 WHERE o.order_status = 'EN_PREPARACION'
                   AND NOT EXISTS (SELECT 1 FROM dispatch d WHERE d.order_id = o.order_id)
                 ORDER BY o.order_id LIMIT 1);
SET @peso := (SELECT SUM(line_weight_kg) FROM order_item WHERE order_id = @pedido);
SET @vehiculo := (SELECT vehicle_id FROM vehicle
                   WHERE vehicle_status = 'DISPONIBLE' AND capacity_kg >= @peso
                   ORDER BY capacity_kg LIMIT 1);
SET @conductor := (SELECT driver_id FROM driver WHERE driver_status = 'DISPONIBLE'
                    ORDER BY driver_id LIMIT 1);
SET @ruta := (SELECT r.route_id FROM route r JOIN orders o
                ON o.destination_municipality = r.destination_municipality
               WHERE o.order_id = @pedido);
SELECT @pedido AS pedido, @peso AS peso_kg, @vehiculo AS vehiculo,
       @conductor AS conductor, @ruta AS ruta;

START TRANSACTION;
  INSERT INTO dispatch (order_id, vehicle_id, driver_id, route_id, assigned_at,
                        departure_at, dispatch_status, cargo_weight_kg, freight_rate_cop)
  VALUES (@pedido, @vehiculo, @conductor, @ruta, NOW(), NOW(), 'EN_TRANSITO', @peso,
          ROUND(30000 + (SELECT distance_km FROM route WHERE route_id = @ruta) * 1500 + @peso * 60, -2));
  SET @nuevo_despacho := LAST_INSERT_ID();
  UPDATE orders  SET order_status = 'EN_TRANSITO' WHERE order_id = @pedido;
  UPDATE vehicle SET vehicle_status = 'EN_RUTA'   WHERE vehicle_id = @vehiculo;
  UPDATE driver  SET driver_status = 'EN_RUTA'    WHERE driver_id = @conductor;
COMMIT;

-- Verificación de persistencia: los cambios quedaron guardados.
SELECT d.dispatch_id, d.order_id, o.order_status, d.dispatch_status,
       v.plate, v.vehicle_status, dr.driver_status
FROM dispatch d
JOIN orders o   ON o.order_id = d.order_id
JOIN vehicle v  ON v.vehicle_id = d.vehicle_id
JOIN driver dr  ON dr.driver_id = d.driver_id
WHERE d.dispatch_id = @nuevo_despacho;


-- ---------------------------------------------------------------------
-- TCL 2 (INTERMEDIO) — ROLLBACK si el peso supera la capacidad
-- ---------------------------------------------------------------------
-- MySQL no permite IF ... THEN fuera de un bloque almacenado, así que la
-- decisión COMMIT/ROLLBACK se encapsula en un procedimiento de apoyo.
DROP PROCEDURE IF EXISTS sp_tcl_asignar_con_control_capacidad;
DELIMITER $$
CREATE PROCEDURE sp_tcl_asignar_con_control_capacidad(
  IN p_order_id BIGINT UNSIGNED, IN p_vehicle_id BIGINT UNSIGNED,
  IN p_driver_id BIGINT UNSIGNED, IN p_route_id BIGINT UNSIGNED)
BEGIN
  DECLARE v_peso DECIMAL(12,3);
  DECLARE v_capacidad DECIMAL(12,2);

  START TRANSACTION;
  SELECT SUM(line_weight_kg) INTO v_peso FROM order_item WHERE order_id = p_order_id;
  SELECT capacity_kg INTO v_capacidad FROM vehicle WHERE vehicle_id = p_vehicle_id;

  INSERT INTO dispatch (order_id, vehicle_id, driver_id, route_id, dispatch_status, cargo_weight_kg)
  VALUES (p_order_id, p_vehicle_id, p_driver_id, p_route_id, 'ASIGNADO', v_peso);

  IF v_peso > v_capacidad THEN
    ROLLBACK;
    SELECT CONCAT('ROLLBACK: el pedido ', p_order_id, ' pesa ', v_peso,
                  ' kg y supera la capacidad del vehículo (', v_capacidad,
                  ' kg). No se guardó la asignación.') AS mensaje;
  ELSE
    COMMIT;
    SELECT CONCAT('COMMIT: pedido ', p_order_id, ' asignado (', v_peso, ' kg de ',
                  v_capacidad, ' kg).') AS mensaje;
  END IF;
END$$
DELIMITER ;

-- Prueba: pedido pesado con la camioneta de menor capacidad.
SET @pedido_pesado := (SELECT o.order_id FROM orders o JOIN order_item oi ON oi.order_id = o.order_id
                        WHERE o.order_status IN ('CONFIRMADO','EN_PREPARACION')
                          AND NOT EXISTS (SELECT 1 FROM dispatch d WHERE d.order_id = o.order_id)
                        GROUP BY o.order_id ORDER BY SUM(oi.line_weight_kg) DESC LIMIT 1);
SET @camioneta := (SELECT vehicle_id FROM vehicle WHERE vehicle_status = 'DISPONIBLE'
                    ORDER BY capacity_kg, vehicle_id LIMIT 1);
SET @conductor2 := (SELECT driver_id FROM driver WHERE driver_status = 'DISPONIBLE'
                     ORDER BY driver_id LIMIT 1);
SET @ruta2 := (SELECT r.route_id FROM route r JOIN orders o
                 ON o.destination_municipality = r.destination_municipality
                WHERE o.order_id = @pedido_pesado);
SELECT COUNT(*) AS despachos_antes FROM dispatch;
CALL sp_tcl_asignar_con_control_capacidad(@pedido_pesado, @camioneta, @conductor2, @ruta2);
SELECT COUNT(*) AS despachos_despues FROM dispatch;   -- mismo número: no se modificó nada

-- Se elimina el procedimiento de apoyo para no confundirlo con los
-- procedimientos de negocio de 08_PROCEDIMIENTOS.sql.
DROP PROCEDURE sp_tcl_asignar_con_control_capacidad;


-- ---------------------------------------------------------------------
-- TCL 3 (AVANZADO) — SAVEPOINT: despacho largo Sincelejo–Majagual
-- ---------------------------------------------------------------------
-- Si falla el registro de la novedad (peaje), se conserva el despacho y
-- el cambio de estado del vehículo. Un error en una sentencia NO deshace
-- la transacción completa en InnoDB: la transacción sigue abierta y se
-- regresa al punto seguro con ROLLBACK TO SAVEPOINT.
-- Se toma el pedido pendiente con el destino más lejano (La Mojana,
-- p. ej. Majagual o Guaranda) y la ruta que corresponde a su destino.
SET @pedido3 := (SELECT o.order_id FROM orders o
                   JOIN route r ON r.destination_municipality = o.destination_municipality
                  WHERE o.order_status IN ('CONFIRMADO','EN_PREPARACION')
                    AND NOT EXISTS (SELECT 1 FROM dispatch d WHERE d.order_id = o.order_id)
                  ORDER BY r.distance_km DESC, o.order_id LIMIT 1);
SET @ruta_larga := (SELECT r.route_id FROM route r JOIN orders o
                      ON o.destination_municipality = r.destination_municipality
                     WHERE o.order_id = @pedido3);
SET @peso3 := (SELECT SUM(line_weight_kg) FROM order_item WHERE order_id = @pedido3);
SET @vehiculo3 := (SELECT vehicle_id FROM vehicle
                    WHERE vehicle_status = 'DISPONIBLE' AND capacity_kg >= @peso3
                    ORDER BY capacity_kg DESC LIMIT 1);
SET @conductor3 := (SELECT driver_id FROM driver WHERE driver_status = 'DISPONIBLE'
                     ORDER BY driver_id DESC LIMIT 1);

START TRANSACTION;
  -- a. Insertar el despacho
  INSERT INTO dispatch (order_id, vehicle_id, driver_id, route_id, assigned_at,
                        departure_at, dispatch_status, cargo_weight_kg, freight_rate_cop)
  VALUES (@pedido3, @vehiculo3, @conductor3, @ruta_larga, NOW(), NOW(),
          'EN_TRANSITO', @peso3,
          ROUND(30000 + (SELECT distance_km FROM route WHERE route_id = @ruta_larga) * 1500 + @peso3 * 60, -2));
  SET @despacho3 := LAST_INSERT_ID();
  -- b. Vehículo a EN_RUTA (y, por coherencia, conductor y pedido)
  UPDATE vehicle SET vehicle_status = 'EN_RUTA' WHERE vehicle_id = @vehiculo3;
  UPDATE driver  SET driver_status  = 'EN_RUTA' WHERE driver_id = @conductor3;
  UPDATE orders  SET order_status   = 'EN_TRANSITO' WHERE order_id = @pedido3;
  -- c. Punto de restauración
  SAVEPOINT sp_despacho_ok;
  -- d. Novedad con un tipo NO permitido: falla por chk_event_type
  --    (ERROR 3819: Check constraint 'chk_event_type' is violated).
  INSERT INTO operational_event (dispatch_id, event_type, description, delay_minutes)
  VALUES (@despacho3, 'PEAJE_SINCELEJO', 'Paso por peaje registrado con código inválido', 5);
  -- e. Volver al punto seguro (descarta solo lo posterior al savepoint)
  ROLLBACK TO SAVEPOINT sp_despacho_ok;
  -- f. Confirmar despacho y estado del vehículo
COMMIT;

-- Verificación: el despacho y el vehículo EN_RUTA se conservaron; la
-- novedad inválida no existe.
SELECT d.dispatch_id, d.dispatch_status, r.route_name, v.plate, v.vehicle_status,
       (SELECT COUNT(*) FROM operational_event ev WHERE ev.dispatch_id = d.dispatch_id) AS novedades
FROM dispatch d
JOIN route r   ON r.route_id = d.route_id
JOIN vehicle v ON v.vehicle_id = d.vehicle_id
WHERE d.dispatch_id = @despacho3;
