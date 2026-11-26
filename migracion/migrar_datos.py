"""ConectaSucre — Migración de DATOS de MySQL 8 a PostgreSQL 16.

Paso 2 de la migración (después de 01_esquema_postgresql.sql).
Lee cada tabla de MySQL en orden de dependencias (padres antes que
hijas), inserta las filas en PostgreSQL con los mismos id, reinicia las
secuencias de identidad y compara el conteo de filas de ambos lados.

Instalación (una sola vez):
    pip install pymysql "psycopg[binary]"

Uso (ajuste usuario y contraseña):
    python migrar_datos.py --mysql-user root --mysql-pass TU_CLAVE \
                           --pg-user postgres --pg-pass TU_CLAVE

En la nube (Aiven): defina la variable PG_URI con la "Service URI" y use
    python migrar_datos.py --mysql-user root --mysql-pass TU_CLAVE

Opcional: --sql-out 02_datos_postgresql.sql genera además un archivo SQL
con todos los INSERT (útil si no se puede conectar a ambos a la vez).
"""
import argparse
import datetime
import decimal
import os
import sys
from urllib.parse import urlsplit, urlunsplit

import pymysql
import psycopg

# Orden que respeta las llaves foráneas (padres primero).
TABLAS = [
    "customer", "individual_customer", "business", "producer", "product",
    "app_user", "app_role", "permission", "user_role", "role_permission",
    "warehouse", "inventory", "stock_movement",
    "carrier", "vehicle", "driver", "route",
    "orders", "order_item", "order_status_history",
    "dispatch", "dispatch_audit", "delivery", "delivery_return", "return_item",
    "operational_event",
]
# [ADAPTACIÓN] En MySQL BOOLEAN se guarda como TINYINT(1) (0/1).
BOOLEANAS = {("app_user", "active"), ("app_role", "active")}
# Columnas de identidad cuyas secuencias se reinician al final.
IDENTIDADES = {
    "customer": "customer_id", "business": "business_id", "producer": "producer_id",
    "product": "product_id", "app_user": "user_id", "app_role": "role_id",
    "permission": "permission_id", "warehouse": "warehouse_id", "stock_movement": "movement_id",
    "carrier": "carrier_id", "vehicle": "vehicle_id", "driver": "driver_id", "route": "route_id",
    "orders": "order_id", "order_status_history": "history_id", "dispatch": "dispatch_id",
    "dispatch_audit": "audit_id", "delivery": "delivery_id", "delivery_return": "return_id",
    "return_item": "return_item_id", "operational_event": "event_id",
}


def literal_sql(v):
    if v is None:
        return "NULL"
    if isinstance(v, bool):
        return "TRUE" if v else "FALSE"
    if isinstance(v, (int, float, decimal.Decimal)):
        return str(v)
    if isinstance(v, (datetime.datetime, datetime.date)):
        return "'" + v.isoformat(sep=" ") + "'" if isinstance(v, datetime.datetime) else "'" + v.isoformat() + "'"
    return "'" + str(v).replace("'", "''") + "'"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mysql-host", default="127.0.0.1")
    ap.add_argument("--mysql-port", type=int, default=3306)
    ap.add_argument("--mysql-user", default="root")
    ap.add_argument("--mysql-pass", default="")
    ap.add_argument("--mysql-db", default="conectasucre")
    ap.add_argument("--pg-host", default="127.0.0.1")
    ap.add_argument("--pg-port", type=int, default=5432)
    ap.add_argument("--pg-user", default="postgres")
    ap.add_argument("--pg-pass", default="")
    ap.add_argument("--pg-db", default="conectasucre")
    ap.add_argument("--pg-uri", help="URI completa de PostgreSQL (p. ej. Aiven); también variable PG_URI")
    ap.add_argument("--sql-out", help="Archivo .sql opcional con los INSERT generados")
    a = ap.parse_args()

    my = pymysql.connect(host=a.mysql_host, port=a.mysql_port, user=a.mysql_user,
                         password=a.mysql_pass, database=a.mysql_db, charset="utf8mb4")
    pg_uri = a.pg_uri or os.environ.get("PG_URI")
    if pg_uri:   # nube (Aiven): misma URI pero apuntando a la base --pg-db
        p = urlsplit(pg_uri)
        pg = psycopg.connect(urlunsplit((p.scheme, p.netloc, "/" + a.pg_db, p.query, p.fragment)))
    else:
        pg = psycopg.connect(host=a.pg_host, port=a.pg_port, user=a.pg_user,
                             password=a.pg_pass, dbname=a.pg_db)
    out = open(a.sql_out, "w", encoding="utf-8") if a.sql_out else None
    if out:
        out.write("-- Datos exportados desde MySQL para PostgreSQL (generado por migrar_datos.py)\n")
        out.write("SET client_encoding = 'UTF8';\nBEGIN;\n")

    resumen = []
    try:
        with pg.transaction():                       # todo o nada en PostgreSQL
            with pg.cursor() as pc:
                for t in TABLAS:
                    with my.cursor() as mc:
                        mc.execute(f"SELECT * FROM `{t}`")
                        cols = [d[0] for d in mc.description]
                        filas = mc.fetchall()
                    idx_bool = [i for i, c in enumerate(cols) if (t, c) in BOOLEANAS]
                    datos = []
                    for f in filas:
                        f = list(f)
                        for i in idx_bool:
                            f[i] = None if f[i] is None else bool(f[i])
                        datos.append(f)
                    if datos:
                        lista = ", ".join(cols)
                        marcas = ", ".join(["%s"] * len(cols))
                        pc.executemany(f"INSERT INTO {t} ({lista}) VALUES ({marcas})", datos)
                        if out:
                            for f in datos:
                                out.write(f"INSERT INTO {t} ({lista}) VALUES ("
                                          + ", ".join(literal_sql(v) for v in f) + ");\n")
                    pc.execute(f"SELECT COUNT(*) FROM {t}")
                    resumen.append((t, len(filas), pc.fetchone()[0]))

                # [ADAPTACIÓN] Reiniciar secuencias: al insertar id explícitos,
                # la identidad de PostgreSQL no avanza sola (MySQL sí ajusta
                # AUTO_INCREMENT automáticamente).
                for t, col in IDENTIDADES.items():
                    sql = (f"SELECT setval(pg_get_serial_sequence('{t}', '{col}'), "
                           f"COALESCE((SELECT MAX({col}) FROM {t}), 0) + 1, false)")
                    pc.execute(sql)
                    if out:
                        out.write(sql + ";\n")
        if out:
            out.write("COMMIT;\n")
    finally:
        if out:
            out.close()
        my.close()
        pg.close()

    print(f"{'tabla':<24}{'MySQL':>8}{'PostgreSQL':>12}  resultado")
    ok = True
    for t, n_my, n_pg in resumen:
        estado = "OK" if n_my == n_pg else "DIFERENCIA"
        ok &= n_my == n_pg
        print(f"{t:<24}{n_my:>8}{n_pg:>12}  {estado}")
    print("\nMigración de datos completa." if ok else "\nATENCIÓN: hay diferencias en los conteos.")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
