# 10_NOSQL — Bitácora de eventos de seguimiento en MongoDB

## ¿Por qué NoSQL para las novedades?

Las novedades en las vías de Sucre no tienen todas la misma forma:

- Un **pinchazo** trae fotos de evidencia y el taller que lo reparó.
- Un **bloqueo de vía** trae la causa, la demora estimada y la autoridad que se informó.
- Una **devolución parcial** trae los productos devueltos y la firma de quien recibió.
- Un **paso por peaje** trae el valor pagado y la categoría del vehículo.
- Un **retraso** puede traer una traza GPS.

En MySQL tendríamos dos opciones malas para guardar esto:
- **Una tabla con decenas de columnas casi siempre vacías.**
- **Una tabla por cada tipo de novedad,** que obliga a cambiar el esquema (`ALTER TABLE`) cada vez que aparece un dato nuevo.

Un **modelo documental (MongoDB)** guarda cada novedad como un documento JSON con los campos comunes obligatorios y un subdocumento `detalle` libre.

## Diseño

- **Base de datos:** `conectasucre_nosql`.
- **Colección:** `bitacora_eventos`.

| Campo | Descripción |
|---|---|
| `_id` | Igual a `operational_event.nosql_document_id` en MySQL (enlace entre los dos modelos) |
| `evento_id_mysql` | `event_id` de la fila relacional |
| `tipo`, `fecha`, `minutos_demora`, `descripcion` | Datos comunes, validados con `$jsonSchema` |
| `referencia` | `{tipo: 'despacho'/'ruta'/'entrega', id}`: a qué se asocia la novedad (regla de negocio 7) |
| `contexto` | Copia de ruta, municipio, placa, conductor y pedido. Se lee sin JOIN, para consulta rápida |
| `ubicacion` | Punto GeoJSON, con índice `2dsphere` para consultas geográficas |
| `detalle` | **Estructura variable:** `evidencias[]`, `firma_recibido{}`, `traza_gps[]`, `valor_cop`… |

**Índices:**
- `{tipo, fecha}`
- `{referencia.tipo, referencia.id}`
- `{contexto.municipio, fecha}`
- `2dsphere` sobre `ubicacion`
- texto en español sobre `descripcion`

**Datos:** `bitacora_eventos.json`, con 92 documentos generados a partir de las novedades del dataset de MySQL.

**Particionado (propuesta):** usar como clave de partición `{contexto.municipio: 1, fecha: 1}`. Las consultas filtran por zona y por periodo, y esta clave evita que todas las escrituras recientes caigan en un solo nodo.

**Replicación:** el clúster de Atlas es un replica set de 3 nodos, y las escrituras se confirman con `writeConcern: majority`.

## Qué resuelve mejor que el modelo relacional

Ejemplos:
- "Novedades con evidencia fotográfica": `find({'detalle.evidencias.tipo': 'foto'})`.
- "Devoluciones con firma": `find({'detalle.firma_recibido': {$exists: true}})`.

Las dos consultas funcionan aunque cada documento tenga campos distintos. Agregar un tipo de novedad nuevo, por ejemplo "inspección de la policía" con sus propios campos, **no requiere cambiar el esquema**.

| Criterio | MySQL (relacional) | MongoDB (documental) |
|---|---|---|
| Estructura | Esquema fijo; un campo nuevo exige `ALTER TABLE` | Esquema flexible; cada documento trae sus campos |
| Datos variables (fotos, GPS, firmas) | Columnas nulas, tablas extra o JSON sin validación | Subdocumentos y arreglos naturales |
| Consultas | JOIN entre muchas tablas; SQL estándar | Lectura de un solo documento con su contexto; agregaciones y consultas geográficas |
| Consistencia | ACID completo y FK (ideal para pedidos y despachos) | Atómico por documento; sin FK (la integridad la controla la aplicación) |
| Escalabilidad | Principalmente vertical (servidor más grande) | Horizontal (sharding por clave de partición) |
| Patrón de acceso | Transacciones del negocio | Muchas escrituras de eventos y lecturas por despacho, zona o periodo |

**Conclusión:** los dos modelos se complementan.
- **MySQL** sigue siendo la fuente oficial de pedidos, despachos y entregas, que necesitan integridad.
- **MongoDB** guarda el detalle variable y pesado de cada novedad.

## Integración con MySQL

1. Cuando un conductor reporta una novedad, la aplicación inserta la fila en `operational_event` dentro de la transacción del despacho y genera `nosql_document_id = 'evt-000123'`.
2. Después escribe el documento en MongoDB con ese mismo `_id`. Si MongoDB no está disponible, el evento queda en una **cola (outbox)** y se reintenta. Así la operación principal nunca se pierde.
3. **Lecturas (enfoque CQRS):**
   - Los reportes oficiales (OTIF, KPI) se calculan en MySQL.
   - Las pantallas de detalle de novedades leen MongoDB por `_id` o por `referencia`.

## Ejecución en MongoDB Atlas

1. Crear una cuenta en MongoDB Atlas y un clúster gratuito **M0**. Crear un usuario de base de datos y permitir el acceso desde tu IP.
2. Instalar **MongoDB Compass**, que trae `mongosh` integrado, o `mongosh` por separado.
3. Desde la carpeta `nosql/` ejecutar:
   ```
   mongosh "CADENA_DE_CONEXION" --file 10_NOSQL.mongodb.js
   ```
   La alternativa es abrir el script en Compass (pestaña Mongosh) y ejecutarlo por secciones, tomando captura de cada resultado.

> **Nota:** el script se revisó con `node --check` (sintaxis) y los datos se validaron como JSON. No se ejecutó contra un MongoDB real en el entorno donde se preparó, así que la primera ejecución en Atlas es la prueba definitiva.
