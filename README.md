# ConectaSucre — Solución de datos para logística y distribución en Sucre

Proyecto del Parcial Final, Corte II, de Bases de Datos (CECAR, 2026-2), "Soluciones de Datos para la Innovación Sostenible" (ODS 9). Caso asignado: **Modelo de Negocio ConectaSucre**, una plataforma logística que organiza pedidos, transporte, rutas, entregas y novedades para productores y negocios de Sucre.

## Estructura del repositorio

```
/scripts_sql     01_DDL.sql ... 09_TRIGGERS.sql y 13_PRUEBAS_RENDIMIENTO.sql (MySQL 8)
/nosql           10_NOSQL.mongodb.js, bitacora_eventos.json, README_NOSQL.md
/vectorial       busqueda_semantica.py, README_VECTORIAL.md
/migracion       01-04 scripts PostgreSQL, migrar_datos.py, ejecutar_sql.py, README_MIGRACION.md
/documentacion   Informe técnico (Word y PDF), diagrama EER y evidencias de ejecución
/tools           Generadores del dataset sintético y de la bitácora NoSQL
```

## Requisitos

| Componente | Versión usada en las pruebas |
|---|---|
| MySQL Server + Workbench | MySQL 8.0.46 (mínimo 8.0.16, necesario para los CHECK) |
| PostgreSQL | 18.7 en Aiven (nube); probado también en 16.15 local |
| MongoDB | Atlas M0 (gratuito) + MongoDB Compass 1.53 |
| Python | 3.10 o superior (`pip install pymysql "psycopg[binary]" sentence-transformers pymongo numpy`) |

## Despliegue paso a paso

### 1. Base relacional en MySQL (Workbench)

Ejecutar los scripts **en orden**, cada uno completo con el rayo ⚡:

| Orden | Script | Contenido |
|---|---|---|
| 1 | `01_DDL.sql` | DROP/CREATE, 26 tablas, ALTER, dataset (82 clientes, 262 pedidos, 651 líneas de pedido, 1.422 cambios de estado, 231 despachos, 212 entregas, 92 novedades) |
| 2 | `02_DML_JOIN.sql` | 3 consultas JOIN del caso (incluye OTIF), LEFT JOIN, HAVING, `OVER()`, UPDATE/DELETE con transacción |
| 3 | `03_DML_SUBCONSULTAS.sql` | 3 subconsultas del caso (NOT EXISTS, HAVING escalar, correlacionada) y 4 complementarias |
| 4 | `04_DCL.sql` | 3 roles nativos, 3 usuarios, REVOKE y verificación en `information_schema` |
| 5 | `05_TCL.sql` | COMMIT, ROLLBACK por capacidad, SAVEPOINT. **Activar "continuar tras errores"** (el TCL 3 falla a propósito) |
| 6 | `06_VISTAS.sql` | 3 vistas |
| 7 | `07_FUNCIONES.sql` | 3 funciones |
| 8 | `08_PROCEDIMIENTOS.sql` | 3 procedimientos |
| 9 | `09_TRIGGERS.sql` | 5 triggers (3 del caso + reglas de negocio 8 y 9) |
| 10 | `13_PRUEBAS_RENDIMIENTO.sql` | Configuración de almacenamiento, EXPLAIN con y sin el índice del caso, EXPLAIN ANALYZE y tiempos de `performance_schema` (no modifica datos) |

- **Pruebas que deben fallar:** en 02, 04, 08 y 09 están comentadas. Se ejecutan una por una con Ctrl+Enter para capturar el error.
- **Si se ejecuta lejos de noviembre de 2026:** en `02_DML_JOIN.sql`, cambiar `@fecha_ref` a `'2026-11-27'`.

### 2. Base documental en MongoDB Atlas

Ver `nosql/README_NOSQL.md`. Forma usada en el proyecto (MongoDB Compass conectado al clúster):
1. En la consola *Open MongoDB shell* de Compass: `use conectasucre_nosql` y crear la colección `bitacora_eventos` con el validador de la sección 1 de `10_NOSQL.mongodb.js`.
2. En la colección: **ADD DATA → Import JSON** con `nosql/bitacora_eventos.json` (92 documentos).
3. Pegar, por secciones, los índices, el CRUD y las consultas de `10_NOSQL.mongodb.js`.

Alternativa por línea de comandos, desde la carpeta `nosql`: `mongosh "CADENA_ATLAS" --file 10_NOSQL.mongodb.js`.

### 3. Búsqueda vectorial

Ver `vectorial/README_VECTORIAL.md`. Modelo por defecto: `intfloat/multilingual-e5-small` (384 dimensiones; se comparó con MiniLM y dio mejores resultados).

```
pip install sentence-transformers pymongo numpy
python vectorial/busqueda_semantica.py --modo local                 # sin base de datos
set "MONGODB_URI=CADENA_ATLAS"                                      # Windows (no queda en pantalla)
python vectorial/busqueda_semantica.py --modo atlas --uri "%MONGODB_URI%"
```

### 4. Migración a PostgreSQL y despliegue en la nube

Ver `migracion/README_MIGRACION.md`. Se desplegó en **Aiven** (plan Free, PostgreSQL 18.7, servicio `conectasucre-pg`). Aiven ya no crea servicios MySQL gratuitos (desde el 6-nov-2026), por eso la base en la nube es la versión migrada a PostgreSQL. MongoDB queda en Atlas.

Desde la carpeta `migracion`, con la *Service URI* de Aiven en una variable:

```
pip install "psycopg[binary]" pymysql
set "PG_URI=postgres://avnadmin:CLAVE@HOST:PUERTO/defaultdb?sslmode=require"
python ejecutar_sql.py --crear-bd
python ejecutar_sql.py 01_esquema_postgresql.sql
python migrar_datos.py --mysql-user migracion --mysql-pass CLAVE_MYSQL
python ejecutar_sql.py 03_objetos_postgresql.sql
python ejecutar_sql.py 04_validacion_postgresql.sql
```

El usuario `migracion` de MySQL es de solo lectura: `CREATE USER 'migracion'@'localhost' IDENTIFIED BY '...'; GRANT SELECT ON conectasucre.* TO 'migracion'@'localhost';`. Si no se puede conectar a MySQL, en lugar de `migrar_datos.py` se ejecuta `python ejecutar_sql.py 02_datos_postgresql.sql`.

El plan gratuito de Aiven se apaga por inactividad: antes de una demostración, entrar a console.aiven.io y encender el servicio (*Power on*).

## Credenciales de prueba (solo entorno académico)

| Usuario | Contraseña | Rol / permisos |
|---|---|---|
| `usr_cliente_tienda1` | `Tienda1_2026!` | `rol_rastreo_cliente`: solo SELECT en orders, dispatch, delivery |
| `usr_despachador1` | `Despacho_2026!` | `rol_despachador_muelle`: INSERT/UPDATE en dispatch y delivery (DELETE revocado) |
| `usr_admin_flota1` | `Flota_2026!` | `rol_admin_flota`: INSERT/UPDATE/DELETE en vehicle, driver, route |

## Decisiones de diseño principales

- **Nombres:** tablas y columnas en inglés (indicación de la docente). Los **valores de estado** van en español, controlados con **CHECK**, como pide el caso.
- **Correspondencia con el caso:**

  | Caso | Este modelo |
  |---|---|
  | `despachos_asignaciones` | `dispatch` |
  | `pedidos` | `orders` |
  | `vehiculos` | `vehicle` |
  | `conductores` | `driver` |
  | `rutas` | `route` |
  | `entregas` | `delivery` |
  | `novedades` | `operational_event` |
  | `auditoria_despachos` | `dispatch_audit` |

- **Peso total del pedido:** es un atributo **derivado**: se calcula con `SUM(order_item.line_weight_kg)` y no se guarda.
- **Novedades:** su contexto relacional va en MySQL, y su detalle variable en MongoDB, enlazados por `nosql_document_id`.

## Pruebas realizadas

- Scripts 01 a 09 y 13 ejecutados en orden en MySQL Workbench 8.0 (MySQL 8.0.46); capturas en `documentacion/evidencias` (prefijos 01 a 13).
- NoSQL y búsqueda vectorial ejecutados en MongoDB Atlas M0 (capturas 10 y 11).
- Migración ejecutada contra PostgreSQL 18.7 en Aiven: 26 tablas con el mismo número de filas, 30 FK, 3 vistas, 5 triggers, 0 huérfanos y mismos resultados de OTIF y penalizaciones que en MySQL (capturas 12). Se encontró y documentó la incompatibilidad 15 (código de error de FK con RESTRICT en PostgreSQL 18).

Por seguridad, las contraseñas de los servicios en la nube no se publican en este repositorio. Para revisar el proyecto, cree sus propios servicios gratuitos y siga los pasos anteriores.
