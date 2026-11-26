-- =====================================================================
-- ConectaSucre — 04_DCL.sql
-- Seguridad con roles y usuarios NATIVOS de MySQL 8 (GRANT / REVOKE),
-- aplicando el principio de menor privilegio.
-- Ejecutar como root (o un usuario con privilegio CREATE ROLE / CREATE
-- USER / GRANT OPTION). Requiere: 01_DDL.sql.
--
-- Credenciales de prueba (solo para el entorno académico):
--   usr_cliente_tienda1 / Tienda1_2026!
--   usr_despachador1    / Despacho_2026!
--   usr_admin_flota1    / Flota_2026!
-- =====================================================================
USE conectasucre;

-- Limpieza para poder re-ejecutar el script sin errores.
DROP USER IF EXISTS 'usr_cliente_tienda1'@'%', 'usr_despachador1'@'%', 'usr_admin_flota1'@'%';
DROP ROLE IF EXISTS 'rol_rastreo_cliente', 'rol_despachador_muelle', 'rol_admin_flota';


-- ---------------------------------------------------------------------
-- DCL 1 (BÁSICO) — Rol de solo lectura para clientes comerciales
-- ---------------------------------------------------------------------
-- Las tiendas consultan el estado de sus envíos, pero no pueden alterar
-- la programación de rutas: solo SELECT en tres tablas.
CREATE ROLE 'rol_rastreo_cliente';
GRANT SELECT ON conectasucre.orders   TO 'rol_rastreo_cliente';
GRANT SELECT ON conectasucre.dispatch TO 'rol_rastreo_cliente';
GRANT SELECT ON conectasucre.delivery TO 'rol_rastreo_cliente';

CREATE USER 'usr_cliente_tienda1'@'%' IDENTIFIED BY 'Tienda1_2026!';
GRANT 'rol_rastreo_cliente' TO 'usr_cliente_tienda1'@'%';
-- Sin esta línea el rol existe pero no se activa al iniciar sesión.
SET DEFAULT ROLE 'rol_rastreo_cliente' TO 'usr_cliente_tienda1'@'%';


-- ---------------------------------------------------------------------
-- DCL 2 (INTERMEDIO) — Despachador de muelle vs. administrador de flota
-- ---------------------------------------------------------------------
-- El despachador asigna conductores y registra entregas, pero no toca
-- las fichas técnicas de vehículos, conductores ni rutas.
-- Nota técnica: en MySQL un UPDATE con WHERE necesita también SELECT
-- sobre la tabla; por eso se otorga SELECT junto con INSERT/UPDATE.
-- Además puede CONSULTAR (no modificar) pedidos, vehículos, conductores
-- y rutas para saber qué asignar.
CREATE ROLE 'rol_despachador_muelle';
GRANT SELECT, INSERT, UPDATE ON conectasucre.dispatch TO 'rol_despachador_muelle';
-- En la configuración inicial también se le dio DELETE sobre delivery;
-- el DCL 3 revoca ese permiso por control de calidad.
GRANT SELECT, INSERT, UPDATE, DELETE ON conectasucre.delivery TO 'rol_despachador_muelle';
GRANT SELECT ON conectasucre.orders  TO 'rol_despachador_muelle';
GRANT SELECT ON conectasucre.vehicle TO 'rol_despachador_muelle';
GRANT SELECT ON conectasucre.driver  TO 'rol_despachador_muelle';
GRANT SELECT ON conectasucre.route   TO 'rol_despachador_muelle';

-- La administración es la única que crea, modifica o da de baja
-- vehículos, conductores y rutas.
CREATE ROLE 'rol_admin_flota';
GRANT SELECT, INSERT, UPDATE, DELETE ON conectasucre.vehicle TO 'rol_admin_flota';
GRANT SELECT, INSERT, UPDATE, DELETE ON conectasucre.driver  TO 'rol_admin_flota';
GRANT SELECT, INSERT, UPDATE, DELETE ON conectasucre.route   TO 'rol_admin_flota';

CREATE USER 'usr_despachador1'@'%' IDENTIFIED BY 'Despacho_2026!';
CREATE USER 'usr_admin_flota1'@'%' IDENTIFIED BY 'Flota_2026!';
GRANT 'rol_despachador_muelle' TO 'usr_despachador1'@'%';
GRANT 'rol_admin_flota'        TO 'usr_admin_flota1'@'%';
SET DEFAULT ROLE 'rol_despachador_muelle' TO 'usr_despachador1'@'%';
SET DEFAULT ROLE 'rol_admin_flota'        TO 'usr_admin_flota1'@'%';


-- ---------------------------------------------------------------------
-- DCL 3 (AVANZADO) — Revocar DELETE sobre delivery al despachador
-- ---------------------------------------------------------------------
-- Antes de revocar: el rol tiene DELETE en delivery.
SELECT grantee, table_name, privilege_type
FROM information_schema.table_privileges
WHERE grantee = "'rol_despachador_muelle'@'%'" AND table_name = 'delivery'
ORDER BY privilege_type;

REVOKE DELETE ON conectasucre.delivery FROM 'rol_despachador_muelle';

-- Después de revocar: DELETE ya no aparece (diccionario de datos).
SELECT grantee, table_name, privilege_type
FROM information_schema.table_privileges
WHERE grantee = "'rol_despachador_muelle'@'%'" AND table_name = 'delivery'
ORDER BY privilege_type;

-- Resumen de privilegios de cada rol.
SHOW GRANTS FOR 'rol_rastreo_cliente';
SHOW GRANTS FOR 'rol_despachador_muelle';
SHOW GRANTS FOR 'rol_admin_flota';
SHOW GRANTS FOR 'usr_despachador1'@'%' USING 'rol_despachador_muelle';


-- =====================================================================
-- PRUEBAS POR PERFIL (evidencia para el informe)
-- =====================================================================
-- En MySQL Workbench cree una conexión nueva para cada usuario
-- (Hostname 127.0.0.1, puerto 3306, usuario y contraseña de arriba).
-- Ejecute cada bloque en la conexión indicada y tome captura del
-- resultado o del error. Las líneas están comentadas porque NO deben
-- ejecutarse con root.
--
-- --- Conexión: usr_cliente_tienda1 -----------------------------------
-- SELECT CURRENT_USER(), CURRENT_ROLE();
-- SELECT dispatch_id, order_id, dispatch_status FROM conectasucre.dispatch LIMIT 5;   -- PERMITIDO
-- UPDATE conectasucre.dispatch SET dispatch_status = 'CANCELADO' WHERE dispatch_id = 1;
--      -- RECHAZADO: ERROR 1142 UPDATE command denied to user 'usr_cliente_tienda1'
-- SELECT * FROM conectasucre.vehicle LIMIT 1;
--      -- RECHAZADO: ERROR 1142 SELECT command denied (no tiene acceso a vehicle)
--
-- --- Conexión: usr_despachador1 --------------------------------------
-- UPDATE conectasucre.dispatch SET departure_at = departure_at WHERE dispatch_id = 1;  -- PERMITIDO
-- UPDATE conectasucre.vehicle SET capacity_kg = 9999 WHERE vehicle_id = 1;
--      -- RECHAZADO: ERROR 1142 UPDATE command denied (ficha técnica)
-- DELETE FROM conectasucre.vehicle WHERE vehicle_id = 24;
--      -- RECHAZADO: ERROR 1142 DELETE command denied (dar de baja vehículo)
-- DELETE FROM conectasucre.delivery WHERE delivery_id = 1;
--      -- RECHAZADO: ERROR 1142 DELETE command denied (revocado en DCL 3)
--
-- --- Conexión: usr_admin_flota1 --------------------------------------
-- UPDATE conectasucre.vehicle SET vehicle_status = vehicle_status WHERE vehicle_id = 1; -- PERMITIDO
-- UPDATE conectasucre.dispatch SET dispatch_status = 'CANCELADO' WHERE dispatch_id = 1;
--      -- RECHAZADO: ERROR 1142 UPDATE command denied (no asigna despachos)
