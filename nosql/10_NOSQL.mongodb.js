// =====================================================================
// ConectaSucre — 10_NOSQL.mongodb.js  (MongoDB Atlas / mongosh)
// Bitácora de eventos de seguimiento (novedades) en un modelo documental.
//
// Cómo ejecutarlo:
//   1. Crear un clúster gratuito M0 en MongoDB Atlas y copiar la cadena
//      de conexión (Connect -> Shell).
//   2. Desde la carpeta /nosql del repositorio:
//        mongosh "mongodb+srv://<cluster>/" --username <usuario> --file 10_NOSQL.mongodb.js
//      o abrir MongoDB Compass -> pestaña "Mongosh" y pegar el script por
//      secciones.
//   Archivo de datos: bitacora_eventos.json (92 documentos generados desde
//   la tabla operational_event de MySQL).
// =====================================================================

const fs = require('fs');
db = db.getSiblingDB('conectasucre_nosql');

// ---------------------------------------------------------------------
// 1. DISEÑO: colección con validación flexible
// ---------------------------------------------------------------------
// Los campos comunes (tipo, fecha, referencia, descripción) son
// obligatorios; el subdocumento "detalle" es LIBRE: cada tipo de novedad
// guarda lo que necesita (fotos, firmas, GPS, valor del peaje...).
// Esto es lo que en MySQL obligaría a muchas columnas nulas o a una
// tabla por tipo de novedad.
db.bitacora_eventos.drop();
db.createCollection('bitacora_eventos', {
  validator: {
    $jsonSchema: {
      bsonType: 'object',
      required: ['_id', 'evento_id_mysql', 'tipo', 'fecha', 'referencia', 'descripcion'],
      properties: {
        _id: { bsonType: 'string', description: 'Igual a operational_event.nosql_document_id en MySQL' },
        evento_id_mysql: { bsonType: 'number' },
        tipo: { enum: ['RETRASO', 'CAMBIO_RUTA', 'DIFICULTAD_ACCESO', 'DEVOLUCION_PARCIAL', 'FALLA_MECANICA',
                       'BLOQUEO_VIA', 'PASO_PEAJE', 'CLIMA', 'ACCIDENTE', 'OTRO'] },
        fecha: { bsonType: 'date' },
        minutos_demora: { bsonType: 'number', minimum: 0 },
        referencia: {
          bsonType: 'object', required: ['tipo', 'id'],
          properties: { tipo: { enum: ['despacho', 'ruta', 'entrega'] }, id: { bsonType: 'number' } }
        },
        descripcion: { bsonType: 'string' },
        detalle: { bsonType: 'object', description: 'Estructura variable según el tipo de novedad' }
      }
    }
  },
  validationLevel: 'moderate'
});

// ---------------------------------------------------------------------
// 2. CARGA DE DATOS
// ---------------------------------------------------------------------
const docs = EJSON.parse(fs.readFileSync('bitacora_eventos.json', 'utf8'));
const res = db.bitacora_eventos.insertMany(docs);
print(`Documentos insertados: ${Object.keys(res.insertedIds).length}`);

// Índices según el patrón de acceso
db.bitacora_eventos.createIndex({ tipo: 1, fecha: -1 });                 // causas frecuentes por periodo
db.bitacora_eventos.createIndex({ 'referencia.tipo': 1, 'referencia.id': 1 }); // eventos de un despacho
db.bitacora_eventos.createIndex({ 'contexto.municipio': 1, fecha: -1 });  // eventos por zona
db.bitacora_eventos.createIndex({ ubicacion: '2dsphere' });              // consultas geográficas
db.bitacora_eventos.createIndex({ descripcion: 'text' }, { default_language: 'spanish' });

// ---------------------------------------------------------------------
// 3. CRUD
// ---------------------------------------------------------------------
// CREATE: novedad nueva con estructura propia (pinchazo con fotos y GPS).
db.bitacora_eventos.insertOne({
  _id: 'evt-900001',
  evento_id_mysql: 900001,
  tipo: 'FALLA_MECANICA',
  fecha: new Date('2026-11-23T10:15:00-05:00'),
  minutos_demora: 45,
  referencia: { tipo: 'despacho', id: 218 },
  contexto: { ruta: 'Sincelejo - Guaranda', municipio: 'Guaranda', placa: 'RTH611' },
  descripcion: 'Pinchazo de llanta delantera cerca de San Marcos, se cambió con el repuesto',
  ubicacion: { type: 'Point', coordinates: [-75.1347, 8.6611] },
  detalle: {
    componente: 'llanta delantera',
    evidencias: [{ tipo: 'foto', url: 'https://storage.conectasucre.co/evidencias/evt-900001-1.jpg' }],
    traza_gps: [{ lon: -75.14, lat: 8.67, minuto: 0 }, { lon: -75.13, lat: 8.66, minuto: 45 }]
  }
});

// READ: todas las novedades de un despacho (mismo id que en MySQL).
db.bitacora_eventos.find({ 'referencia.tipo': 'despacho', 'referencia.id': 218 },
                         { tipo: 1, fecha: 1, descripcion: 1, detalle: 1 });

// READ: novedades que tienen evidencia fotográfica (campo que solo
// existe en algunos documentos).
db.bitacora_eventos.find({ 'detalle.evidencias.tipo': 'foto' }, { _id: 1, tipo: 1, 'contexto.placa': 1 });

// UPDATE: agregar una evidencia más a un documento existente ($push).
db.bitacora_eventos.updateOne(
  { _id: 'evt-900001' },
  { $push: { 'detalle.evidencias': { tipo: 'foto', url: 'https://storage.conectasucre.co/evidencias/evt-900001-2.jpg' } },
    $set: { 'detalle.taller': 'Montallantas El Cruce, San Marcos' } }
);

// DELETE: eliminar el documento de prueba.
db.bitacora_eventos.deleteOne({ _id: 'evt-900001' });

// ---------------------------------------------------------------------
// 4. CONSULTAS RELEVANTES PARA EL NEGOCIO
// ---------------------------------------------------------------------
// 4.1 Causas más frecuentes de novedades y demora total (requisito del caso)
db.bitacora_eventos.aggregate([
  { $group: { _id: '$tipo', cantidad: { $sum: 1 }, minutos: { $sum: '$minutos_demora' } } },
  { $sort: { cantidad: -1 } }
]);

// 4.2 Municipios con más demora acumulada por clima o bloqueos
db.bitacora_eventos.aggregate([
  { $match: { tipo: { $in: ['CLIMA', 'BLOQUEO_VIA'] } } },
  { $group: { _id: '$contexto.municipio', eventos: { $sum: 1 }, demora_horas: { $sum: { $divide: ['$minutos_demora', 60] } } } },
  { $sort: { demora_horas: -1 } },
  { $limit: 5 }
]);

// 4.3 Devoluciones parciales con firma de recibido (subdocumento variable)
db.bitacora_eventos.find(
  { tipo: 'DEVOLUCION_PARCIAL', 'detalle.firma_recibido': { $exists: true } },
  { 'contexto.pedido': 1, 'detalle.motivo': 1, 'detalle.firma_recibido.nombre': 1 }
);

// 4.4 Geolocalización: novedades a menos de 40 km de Sincelejo
db.bitacora_eventos.find({
  ubicacion: { $near: { $geometry: { type: 'Point', coordinates: [-75.3978, 9.3047] }, $maxDistance: 40000 } }
}, { tipo: 1, 'contexto.municipio': 1 }).limit(10);

// 4.5 Búsqueda de texto (por palabras; la búsqueda semántica está en 11_VECTORIAL)
db.bitacora_eventos.find({ $text: { $search: 'llanta motor radiador' } },
                         { score: { $meta: 'textScore' }, descripcion: 1 })
                   .sort({ score: { $meta: 'textScore' } }).limit(5);

// 4.6 Promedio de peajes pagados por ruta (dato que solo existe en PASO_PEAJE)
db.bitacora_eventos.aggregate([
  { $match: { tipo: 'PASO_PEAJE' } },
  { $group: { _id: '$contexto.ruta', pasos: { $sum: 1 }, promedio_cop: { $avg: '$detalle.valor_cop' } } },
  { $sort: { pasos: -1 } }
]);

// ---------------------------------------------------------------------
// 5. ESCALABILIDAD (propuesta; en Atlas M0 no se puede particionar)
// ---------------------------------------------------------------------
// Clave de partición propuesta para un clúster con sharding:
//   sh.shardCollection('conectasucre_nosql.bitacora_eventos', { 'contexto.municipio': 1, fecha: 1 })
// Por qué: las consultas filtran por zona y periodo, y la combinación
// reparte los datos sin concentrar todas las escrituras recientes en un
// solo nodo. Replicación: Atlas usa un replica set de 3 nodos; las
// escrituras se confirman con writeConcern { w: 'majority' }.
print('10_NOSQL terminado');
