"""Genera los documentos de la bitácora de eventos (MongoDB) a partir de
los eventos de MySQL (operational_event) y su contexto (ruta, vehículo,
conductor). Cada documento usa como _id el nosql_document_id de MySQL,
que es el enlace entre los dos modelos.

Salida: nosql/bitacora_eventos.json (Extended JSON, importable con
MongoDB Compass o mongoimport --jsonArray) y nosql/10_NOSQL.mongodb.js.
"""
import json
import random
import sys
from pathlib import Path

import pymysql

random.seed(7)
OUT = Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)

# Coordenadas aproximadas de las cabeceras municipales (lat, lon).
COORD = {
    "Sincelejo": (9.3047, -75.3978), "Corozal": (9.3183, -75.2933), "Sampués": (9.1836, -75.3817),
    "Morroa": (9.3333, -75.3061), "Los Palmitos": (9.3794, -75.2681), "Palmito": (9.3331, -75.5414),
    "Tolú Viejo": (9.4500, -75.4400), "Santiago de Tolú": (9.5239, -75.5814), "Coveñas": (9.4044, -75.6797),
    "San Onofre": (9.7364, -75.5236), "Ovejas": (9.5256, -75.2272), "Chalán": (9.5450, -75.3150),
    "Colosó": (9.4939, -75.3533), "San Juan de Betulia": (9.2736, -75.2414), "Sincé": (9.2436, -75.1464),
    "Galeras": (9.1611, -75.0481), "San Pedro": (9.3956, -75.0647), "El Roble": (9.1017, -75.1950),
    "San Marcos": (8.6611, -75.1347), "San Benito Abad": (8.9294, -75.0272), "Majagual": (8.5408, -74.6233),
    "Guaranda": (8.4675, -74.5369),
}

con = pymysql.connect(host="127.0.0.1", user="migra", password="migra", database="conectasucre", charset="utf8mb4")
cur = con.cursor(pymysql.cursors.DictCursor)
cur.execute("""
SELECT ev.*,
       COALESCE(r1.route_name, r2.route_name, r3.route_name) AS ruta,
       COALESCE(r1.destination_municipality, r2.destination_municipality, r3.destination_municipality) AS municipio,
       COALESCE(v1.plate, v3.plate) AS placa, COALESCE(v1.vehicle_type, v3.vehicle_type) AS tipo_vehiculo,
       COALESCE(CONCAT(d1.first_name,' ',d1.last_name), CONCAT(d3.first_name,' ',d3.last_name)) AS conductor,
       COALESCE(o1.order_number, o3.order_number) AS pedido
FROM operational_event ev
LEFT JOIN dispatch ds1 ON ds1.dispatch_id = ev.dispatch_id
LEFT JOIN route r1 ON r1.route_id = ds1.route_id
LEFT JOIN vehicle v1 ON v1.vehicle_id = ds1.vehicle_id
LEFT JOIN driver d1 ON d1.driver_id = ds1.driver_id
LEFT JOIN orders o1 ON o1.order_id = ds1.order_id
LEFT JOIN route r2 ON r2.route_id = ev.route_id
LEFT JOIN delivery e3 ON e3.delivery_id = ev.delivery_id
LEFT JOIN dispatch ds3 ON ds3.dispatch_id = e3.dispatch_id
LEFT JOIN route r3 ON r3.route_id = ds3.route_id
LEFT JOIN vehicle v3 ON v3.vehicle_id = ds3.vehicle_id
LEFT JOIN driver d3 ON d3.driver_id = ds3.driver_id
LEFT JOIN orders o3 ON o3.order_id = ds3.order_id
ORDER BY ev.event_id""")
rows = cur.fetchall()

COMPONENTES = ["radiador", "llanta trasera", "sistema eléctrico", "frenos", "correa del ventilador", "batería"]
PEAJES = ["Peaje de la Troncal de Occidente", "Peaje vía a La Mojana"]

def punto(mun):
    a, b = COORD["Sincelejo"], COORD.get(mun, COORD["Sincelejo"])
    f = random.uniform(0.3, 0.9)
    return [round(a[1] + (b[1] - a[1]) * f, 5), round(a[0] + (b[0] - a[0]) * f, 5)]  # GeoJSON: [lon, lat]

docs = []
for r in rows:
    tipo = r["event_type"]
    if r["dispatch_id"]:
        ref = {"tipo": "despacho", "id": r["dispatch_id"]}
    elif r["route_id"]:
        ref = {"tipo": "ruta", "id": r["route_id"]}
    else:
        ref = {"tipo": "entrega", "id": r["delivery_id"]}
    doc = {
        "_id": r["nosql_document_id"],
        "evento_id_mysql": r["event_id"],
        "tipo": tipo,
        "fecha": {"$date": r["occurred_at"].strftime("%Y-%m-%dT%H:%M:%S-05:00")},
        "minutos_demora": r["delay_minutes"],
        "referencia": ref,
        "contexto": {k: v for k, v in {"ruta": r["ruta"], "municipio": r["municipio"], "placa": r["placa"],
                                        "tipo_vehiculo": r["tipo_vehiculo"], "conductor": r["conductor"],
                                        "pedido": r["pedido"]}.items() if v},
        "descripcion": r["description"],
        "ubicacion": {"type": "Point", "coordinates": punto(r["municipio"])},
    }
    # Detalle variable según el tipo de novedad (la razón de usar NoSQL).
    if tipo == "FALLA_MECANICA":
        doc["detalle"] = {"componente": random.choice(COMPONENTES),
                          "requirio_grua": random.random() < 0.3,
                          "evidencias": [{"tipo": "foto", "url": f"https://storage.conectasucre.co/evidencias/{r['nosql_document_id']}-{i}.jpg"}
                                         for i in range(1, random.randint(2, 4))]}
    elif tipo == "BLOQUEO_VIA":
        doc["detalle"] = {"causa": random.choice(["manifestación comunitaria", "protesta de mototaxistas", "derrumbe", "accidente de terceros"]),
                          "demora_estimada_min": r["delay_minutes"], "autoridad_informada": random.choice(["Policía de Carreteras", "Alcaldía", None])}
    elif tipo == "CLIMA":
        doc["detalle"] = {"fenomeno": random.choice(["aguacero", "inundación", "tormenta eléctrica"]),
                          "nivel_agua_cm": random.choice([None, 20, 35, 50]), "via_destapada": random.random() < 0.5}
    elif tipo == "DEVOLUCION_PARCIAL":
        doc["detalle"] = {"motivo": random.choice(["empaque mojado", "producto golpeado", "calidad no aceptada"]),
                          "firma_recibido": {"nombre": f"Recibe {r['event_id']}", "imagen_url": f"https://storage.conectasucre.co/firmas/{r['nosql_document_id']}.png"},
                          "fotos": [f"https://storage.conectasucre.co/evidencias/{r['nosql_document_id']}-1.jpg"]}
    elif tipo == "PASO_PEAJE":
        doc["detalle"] = {"peaje": random.choice(PEAJES), "valor_cop": random.choice([12900, 13800, 15200]), "categoria_vehiculo": random.choice(["II", "III"])}
    elif tipo == "DIFICULTAD_ACCESO":
        doc["detalle"] = {"tipo_via": random.choice(["destapada", "urbana", "puente de madera"]), "intentos": random.randint(1, 3)}
    elif tipo in ("RETRASO", "CAMBIO_RUTA"):
        doc["detalle"] = {"traza_gps": [{"lon": doc["ubicacion"]["coordinates"][0] + i * 0.01,
                                         "lat": doc["ubicacion"]["coordinates"][1] + i * 0.008,
                                         "minuto": i * 15} for i in range(random.randint(3, 6))]}
    docs.append(doc)

(OUT / "bitacora_eventos.json").write_text(json.dumps(docs, ensure_ascii=False, indent=1), encoding="utf-8")
print(len(docs), "documentos")
