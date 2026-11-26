"""ConectaSucre — Ejecuta los scripts .sql de la migración en PostgreSQL
(local o en la nube, por ejemplo Aiven) sin instalar pgAdmin ni psql.

Muestra en pantalla cada resultado (tablas) y los mensajes NOTICE, para
tomar las capturas de evidencia.

Instalación (una sola vez):
    pip install "psycopg[binary]"

Uso:
    set "PG_URI=postgres://avnadmin:CLAVE@HOST:PUERTO/defaultdb?sslmode=require"
    python ejecutar_sql.py --crear-bd                 (crea la base conectasucre)
    python ejecutar_sql.py 01_esquema_postgresql.sql
    python ejecutar_sql.py 03_objetos_postgresql.sql
    python ejecutar_sql.py 04_validacion_postgresql.sql

La URI se toma de --uri o de la variable de entorno PG_URI. Los scripts
se ejecutan sobre la base indicada en --bd (por defecto: conectasucre).
"""
import argparse
import os
import sys
import time
from urllib.parse import urlsplit, urlunsplit

import psycopg


def uri_con_bd(uri, bd):
    """Devuelve la misma URI pero apuntando a otra base de datos."""
    p = urlsplit(uri)
    return urlunsplit((p.scheme, p.netloc, "/" + bd, p.query, p.fragment))


def imprimir_tabla(cur, max_filas=40):
    cols = [c.name for c in cur.description]
    filas = cur.fetchall()
    texto = [[("" if v is None else str(v)) for v in f] for f in filas[:max_filas]]
    anchos = [min(60, max([len(c)] + [len(f[i]) for f in texto])) for i, c in enumerate(cols)]
    linea = "+" + "+".join("-" * (a + 2) for a in anchos) + "+"
    print(linea)
    print("| " + " | ".join(c.ljust(a)[:a] for c, a in zip(cols, anchos)) + " |")
    print(linea)
    for f in texto:
        print("| " + " | ".join(v.ljust(a)[:a] for v, a in zip(f, anchos)) + " |")
    print(linea)
    extra = f" (se muestran {max_filas})" if len(filas) > max_filas else ""
    print(f"{len(filas)} fila(s){extra}\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("archivo", nargs="?", help="Script .sql a ejecutar")
    ap.add_argument("--uri", help="URI de PostgreSQL (o variable de entorno PG_URI)")
    ap.add_argument("--bd", default="conectasucre", help="Base de datos de trabajo")
    ap.add_argument("--crear-bd", action="store_true", help="Crea la base --bd si no existe")
    a = ap.parse_args()

    uri = a.uri or os.environ.get("PG_URI")
    if not uri:
        ap.error("indique --uri o la variable de entorno PG_URI")

    if a.crear_bd:
        with psycopg.connect(uri, autocommit=True) as c:
            existe = c.execute("SELECT 1 FROM pg_database WHERE datname = %s", (a.bd,)).fetchone()
            if existe:
                print(f"La base {a.bd} ya existe.")
            else:
                c.execute(f'CREATE DATABASE "{a.bd}" ENCODING \'UTF8\'')
                print(f"Base {a.bd} creada.")
            print(c.execute("SELECT version()").fetchone()[0])
        if not a.archivo:
            return

    if not a.archivo:
        ap.error("indique el archivo .sql a ejecutar")

    sql = open(a.archivo, encoding="utf-8").read()
    with psycopg.connect(uri_con_bd(uri, a.bd), autocommit=True) as conn:
        conn.add_notice_handler(lambda d: print(f"NOTICE: {d.message_primary}"))
        print(f"Servidor: {conn.info.host}  |  Base: {conn.info.dbname}  |  Archivo: {a.archivo}\n")
        t0 = time.time()
        try:
            with conn.cursor() as cur:
                cur.execute(sql)                      # todas las sentencias del archivo
                while True:
                    if cur.description:               # la sentencia devolvió filas
                        imprimir_tabla(cur)
                    if not cur.nextset():
                        break
        except psycopg.Error as e:
            print(f"\nERROR: {e}")
            sys.exit(1)
        print(f"Archivo ejecutado sin errores en {time.time() - t0:.1f} s.")


if __name__ == "__main__":
    main()
