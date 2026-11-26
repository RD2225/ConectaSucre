"""ConectaSucre — 11_VECTORIAL: búsqueda semántica de incidentes.

Convierte las descripciones de las novedades en vectores (embeddings) y
busca incidentes PARECIDOS EN SIGNIFICADO, aunque no compartan palabras.

Modelo: sentence-transformers "paraphrase-multilingual-MiniLM-L12-v2"
(gratuito, entiende español, vectores de 384 dimensiones).

Instalación (una sola vez):
    pip install sentence-transformers pymongo numpy

Modos de uso:
  1) Local, sin base de datos (para probar rápido):
       python busqueda_semantica.py --modo local
  2) MongoDB Atlas Vector Search (almacenamiento vectorial real):
       python busqueda_semantica.py --modo atlas --uri "mongodb+srv://USUARIO:CLAVE@cluster.../"
     Crea la colección incidentes_vectoriales, guarda los embeddings,
     crea el índice vectorial y ejecuta consultas con $vectorSearch.

Consulta propia:
       python busqueda_semantica.py --modo local --consulta "el camión se quedó sin frenos"
"""
import argparse
import json
import os
import time
from pathlib import Path

import numpy as np

MODELOS = {
    # nombre corto: (modelo de Hugging Face, prefijo consulta, prefijo documento)
    "minilm": ("paraphrase-multilingual-MiniLM-L12-v2", "", ""),
    # E5 está entrenado para BÚSQUEDA (consulta -> documento); exige prefijos.
    "e5": ("intfloat/multilingual-e5-small", "query: ", "passage: "),
}
PREF_Q = PREF_D = ""
DIM = 384  # ambos modelos generan vectores de 384 dimensiones
BASE = Path(__file__).resolve().parent

# Cinco relatos informales de despachadores (situaciones típicas en las
# vías de Sucre: Montes de María, Troncal de Occidente, La Mojana).
INCIDENTES_CLAVE = [
    "Camión varado por calentamiento de motor subiendo la serranía de San Jacinto",
    "Falla en el sistema de refrigeración del radiador a la altura de Corozal",
    "Se pinchó una llanta trasera entrando a Sampués y tocó cambiarla en la berma",
    "La vía hacia Majagual quedó inundada por la creciente del río y el carro no pudo pasar",
    "Bloqueo de la Troncal de Occidente por protesta de la comunidad en Los Palmitos",
]

# (consulta, palabra que usaría una búsqueda tradicional con LIKE)
CONSULTAS_DEMO = [
    ("daño en el motor del vehículo", "daño"),      # LIKE '%daño%' no encuentra nada
    ("el carro se recalentó en la subida", "recalentó"),
    ("no se pudo pasar por el agua", "agua"),
    ("problema con una rueda", "rueda"),
]


def cargar_incidentes():
    """Relatos clave + descripciones reales de la bitácora (si existe)."""
    textos = [{"_id": f"inc-{i:03d}", "descripcion": t, "origen": "relato_despachador"}
              for i, t in enumerate(INCIDENTES_CLAVE, 1)]
    ruta = BASE.parent / "nosql" / "bitacora_eventos.json"
    if ruta.exists():
        vistos = set(INCIDENTES_CLAVE)
        for d in json.loads(ruta.read_text(encoding="utf-8")):
            if d["descripcion"] not in vistos:          # una vez cada descripción distinta
                vistos.add(d["descripcion"])
                textos.append({"_id": d["_id"], "descripcion": d["descripcion"],
                               "tipo": d["tipo"], "origen": "bitacora_eventos"})
    return textos


def busqueda_like(incidentes, palabra):
    """Simula WHERE descripcion LIKE '%palabra%' (coincidencia exacta)."""
    return [x["descripcion"] for x in incidentes if palabra.lower() in x["descripcion"].lower()]


def modo_local(modelo, incidentes, consultas, k):
    t0 = time.time()
    matriz = modelo.encode([PREF_D + x["descripcion"] for x in incidentes], normalize_embeddings=True)
    print(f"Embeddings generados: {matriz.shape[0]} incidentes x {matriz.shape[1]} dimensiones "
          f"({time.time() - t0:.1f} s)\n")
    for q, palabra in consultas:
        vq = modelo.encode([PREF_Q + q], normalize_embeddings=True)[0]
        sim = matriz @ vq                     # similitud coseno (vectores normalizados)
        orden = np.argsort(-sim)[:k]
        print(f"CONSULTA: «{q}»")
        print(f"  LIKE '%{palabra}%' -> {len(busqueda_like(incidentes, palabra))} resultados")
        for pos, i in enumerate(orden, 1):
            print(f"  {pos}. [{sim[i]:.3f}] {incidentes[i]['descripcion']}")
        print()


def modo_atlas(modelo, incidentes, consultas, k, uri):
    from pymongo import MongoClient
    from pymongo.operations import SearchIndexModel

    col = MongoClient(uri)["conectasucre_nosql"]["incidentes_vectoriales"]
    col.drop()
    vectores = modelo.encode([PREF_D + x["descripcion"] for x in incidentes], normalize_embeddings=True)
    for x, v in zip(incidentes, vectores):
        x["embedding"] = v.tolist()
    col.insert_many(incidentes)
    print(f"Insertados {col.count_documents({})} documentos con embedding de {DIM} dimensiones.")

    col.create_search_index(SearchIndexModel(
        name="idx_vector_incidentes", type="vectorSearch",
        definition={"fields": [{"type": "vector", "path": "embedding",
                                "numDimensions": DIM, "similarity": "cosine"},
                               {"type": "filter", "path": "tipo"}]}))
    print("Índice vectorial creado; esperando a que esté listo...")
    while True:
        estado = list(col.list_search_indexes("idx_vector_incidentes"))
        if estado and estado[0].get("queryable"):
            break
        time.sleep(5)

    for q, _ in consultas:
        vq = modelo.encode([PREF_Q + q], normalize_embeddings=True)[0].tolist()
        res = col.aggregate([
            {"$vectorSearch": {"index": "idx_vector_incidentes", "path": "embedding",
                               "queryVector": vq, "numCandidates": 100, "limit": k}},
            {"$project": {"_id": 0, "descripcion": 1, "tipo": 1,
                          "score": {"$meta": "vectorSearchScore"}}}])
        print(f"\nCONSULTA: «{q}»")
        for pos, d in enumerate(res, 1):
            print(f"  {pos}. [{d['score']:.3f}] {d['descripcion']}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--modo", choices=["local", "atlas"], default="local")
    ap.add_argument("--uri", help="Cadena de conexión de MongoDB Atlas (modo atlas)")
    ap.add_argument("--consulta", action="append", help="Consulta propia (se puede repetir)")
    ap.add_argument("-k", type=int, default=3, help="Número de resultados")
    ap.add_argument("--modelo", choices=list(MODELOS), default="e5",
                    help="e5 (entrenado para búsqueda, por defecto) o minilm (paráfrasis)")
    a = ap.parse_args()

    global PREF_Q, PREF_D
    MODELO, PREF_Q, PREF_D = MODELOS[a.modelo]

    from sentence_transformers import SentenceTransformer
    print(f"Cargando modelo {MODELO} (la primera vez se descarga)...")
    modelo = SentenceTransformer(MODELO)
    incidentes = cargar_incidentes()
    # Para consultas propias, la palabra LIKE es la más larga de la consulta.
    consultas = [(c, max(c.split(), key=len)) for c in a.consulta] if a.consulta else CONSULTAS_DEMO
    if a.modo == "local":
        modo_local(modelo, incidentes, consultas, a.k)
    else:
        uri = a.uri or os.environ.get("MONGODB_URI")
        if not uri:
            ap.error("en modo atlas use --uri o la variable de entorno MONGODB_URI")
        modo_atlas(modelo, incidentes, consultas, a.k, uri)


if __name__ == "__main__":
    main()
