"""Genera el dataset sintético de ConectaSucre (sección 4 de 01_DDL.sql).

Los datos son ficticios pero coherentes con el contexto de Sucre.
Semilla fija: siempre produce el mismo resultado.
Salida: parts/01b_datos.sql y eventos.json (insumo para MongoDB / vectorial).
"""
import json
import random
import sys
from datetime import datetime, timedelta, date
from pathlib import Path

random.seed(2026)
OUT = Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)

def q(v):
    if v is None:
        return "NULL"
    if isinstance(v, bool):
        return "TRUE" if v else "FALSE"
    if isinstance(v, (int, float)):
        return str(v)
    if isinstance(v, datetime):
        return "'" + v.strftime("%Y-%m-%d %H:%M:%S") + "'"
    if isinstance(v, date):
        return "'" + v.strftime("%Y-%m-%d") + "'"
    return "'" + str(v).replace("\\", "\\\\").replace("'", "''") + "'"

blocks = []
counts = {}

def insert(table, cols, rows, chunk=200):
    counts[table] = counts.get(table, 0) + len(rows)
    out = [f"-- {table}: {len(rows)} filas"]
    for i in range(0, len(rows), chunk):
        part = rows[i:i + chunk]
        vals = ",\n".join("  (" + ", ".join(q(v) for v in r) + ")" for r in part)
        out.append(f"INSERT INTO {table} ({', '.join(cols)}) VALUES\n{vals};")
    blocks.append("\n".join(out))

# ------------------------------------------------------------------ rutas
# (municipio destino, km aproximados desde Sincelejo)
DEST = [
    ("Sincelejo", 8), ("Corozal", 14), ("Sampués", 18), ("Morroa", 16),
    ("Los Palmitos", 27), ("Palmito", 22), ("Tolú Viejo", 26),
    ("Santiago de Tolú", 42), ("Coveñas", 46), ("San Onofre", 72),
    ("Ovejas", 48), ("Chalán", 44), ("Colosó", 38), ("San Juan de Betulia", 30),
    ("Sincé", 42), ("Galeras", 58), ("San Pedro", 52), ("El Roble", 36),
    ("San Marcos", 112), ("San Benito Abad", 86), ("Majagual", 215), ("Guaranda", 245),
]
routes = []
for i, (m, km) in enumerate(DEST, 1):
    name = "Sincelejo Urbano" if m == "Sincelejo" else f"Sincelejo - {m}"
    routes.append((i, name, "Sincelejo", m, float(km), "ACTIVO"))
route_by_mun = {r[3]: r for r in routes}
insert("route", ["route_id", "route_name", "origin_municipality", "destination_municipality", "distance_km", "status"], routes)
MUNS = [d[0] for d in DEST]

# --------------------------------------------------------------- clientes
FIRST = ["Carlos", "Ana", "Luis", "María", "José", "Rosa", "Pedro", "Luz", "Andrés", "Diana",
         "Jorge", "Paola", "Rafael", "Yuleidis", "Hernán", "Katherine", "Óscar", "Nelly", "Iván", "Marcela"]
LAST = ["Pérez", "Martínez", "Gómez", "Salgado", "Herrera", "Mercado", "Vergara", "Banquez", "Chamorro",
        "Ricardo", "Tovar", "Montes", "Arrieta", "Paternina", "Sierra", "Olivera", "Díaz", "Contreras"]
SHOP = ["Supermercado", "Tienda", "Autoservicio", "Minimercado", "Distribuidora", "Granero", "Fruver", "Restaurante"]
SHOPN = ["El Ahorro", "La Esquina", "Don Pedro", "La Sabana", "El Progreso", "San José", "La Economía",
         "El Porvenir", "La Bendición", "Mi Barrio", "El Sabanero", "Los Andes", "La Floresta",
         "El Triunfo", "La Esperanza", "Santa Lucía", "El Paisa", "Costa Fresca", "La 25", "El Llanero"]

PRODUCERS = [
    ("Asociación de Ñameros de Betulia", "San Juan de Betulia", "Zona rural de Betulia",
     [("Ñame espino bulto 40 kg", 40, 95000), ("Ñame diamante bulto 40 kg", 40, 118000), ("Ñame criollo caja 20 kg", 20, 52000)]),
    ("Lácteos El Rodeo S.A.S.", "Corozal", "Sabanas de Corozal",
     [("Queso costeño bloque 2.5 kg", 2.5, 42000), ("Suero costeño galón 4 kg", 4, 26000), ("Leche cruda cantina 40 kg", 40, 70000)]),
    ("Arrocera La Mojana", "Majagual", "La Mojana sucreña",
     [("Arroz blanco bulto 50 kg", 50, 165000), ("Arroz paddy bulto 62 kg", 62, 120000)]),
    ("Cooperativa Ajonjolinera de Morroa", "Morroa", "Montes de María - Morroa",
     [("Ajonjolí en grano saco 25 kg", 25, 210000), ("Aceite de ajonjolí caja 12 L", 11.5, 186000), ("Hamaca artesanal Morroa", 3.2, 230000)]),
    ("Yuqueros Unidos de Sampués", "Sampués", "Vereda Mateo Pérez",
     [("Yuca criolla bulto 40 kg", 40, 60000), ("Almidón de yuca bulto 25 kg", 25, 98000), ("Sombrero vueltiao 21 vueltas", 0.4, 180000)]),
    ("Frutales de Colosó", "Colosó", "Montes de María - Colosó",
     [("Aguacate hass caja 20 kg", 20, 150000), ("Aguacate criollo caja 20 kg", 20, 90000), ("Miel de abejas caja 24 frascos", 12, 240000)]),
    ("Mangos de Corozal", "Corozal", "Fincas de Corozal",
     [("Mango de azúcar caja 18 kg", 18, 54000), ("Mango tommy caja 18 kg", 18, 72000)]),
    ("Plataneros de Tolú Viejo", "Tolú Viejo", "Vereda La Piche",
     [("Plátano hartón racimo 25 kg", 25, 45000), ("Plátano verde caja 20 kg", 20, 40000), ("Guineo caja 18 kg", 18, 30000)]),
    ("Pesquera Golfo de Morrosquillo", "Coveñas", "Golfo de Morrosquillo",
     [("Pescado bocachico nevera 30 kg", 30, 420000), ("Camarón congelado caja 10 kg", 10, 380000), ("Mojarra roja nevera 30 kg", 30, 390000)]),
    ("Panelera Montes de María", "Ovejas", "Ovejas - Montes de María",
     [("Panela bulto 24 kg", 24, 96000), ("Tabaco negro paca 30 kg", 30, 450000)]),
    ("Avícola La Sabana", "Sincelejo", "Corregimiento Chocho",
     [("Huevo AA cubeta x30 (canasta 12 cubetas)", 21, 168000), ("Pollo entero caja 20 kg", 20, 190000), ("Gallina criolla jaula 15 kg", 15, 210000)]),
    ("Hortalizas San Pedro", "San Pedro", "Vereda Manizales",
     [("Ají dulce caja 10 kg", 10, 45000), ("Tomate chonto caja 22 kg", 22, 70000), ("Maíz amarillo bulto 50 kg", 50, 85000),
      ("Frijol cabecita negra bulto 25 kg", 25, 160000), ("Ahuyama unidad grande", 6, 9000), ("Berenjena caja 15 kg", 15, 38000)]),
]

customers, individuals, businesses, producers, products = [], [], [], [], []
cid = bid = pid = prid = 0
used_mail = set()

def mail(base):
    base = base.lower()
    for a, b in (("á", "a"), ("é", "e"), ("í", "i"), ("ó", "o"), ("ú", "u"), ("ñ", "n"), (" ", "."), ("'", "")):
        base = base.replace(a, b)
    base = "".join(ch for ch in base if ch.isalnum() or ch == ".")
    m, k = f"{base}@correo.co", 2
    while m in used_mail:
        m, k = f"{base}{k}@correo.co", k + 1
    used_mail.add(m)
    return m

def created():
    return datetime(2026, 1, 10) + timedelta(days=random.randint(0, 130), hours=random.randint(7, 17))

def phone():
    return "3" + str(random.choice([0, 1, 2, 5])) + str(random.randint(10000000, 99999999))

tax_seq = 900100000
for name, mun, zone, prods in PRODUCERS:
    cid += 1; bid += 1; prid += 1; tax_seq += 137
    customers.append((cid, "BUSINESS", mail(name.split()[0] + "." + mun), phone(), f"Vía principal km {random.randint(1, 15)}", mun, "Sucre", "ACTIVO", created()))
    businesses.append((bid, cid, name, f"{tax_seq}-{random.randint(0, 9)}", f"{random.choice(FIRST)} {random.choice(LAST)}", "PRODUCER", "Régimen simple", "ACTIVO"))
    producers.append((prid, bid, zone, f"{random.choice(FIRST)} {random.choice(LAST)}", "ACTIVO"))
    for pname, w, price in prods:
        pid += 1
        unit = "UNIDAD" if "unidad" in pname.lower() or "Hamaca" in pname or "Sombrero" in pname else "EMPAQUE"
        products.append((pid, prid, pname, f"{pname} producido por {name}", unit, w, float(price), "ACTIVO"))

buyer_ids = []
retail_muns = MUNS[:]
for i in range(52):
    cid += 1; bid += 1; tax_seq += 211
    mun = random.choice(retail_muns)
    name = f"{random.choice(SHOP)} {random.choice(SHOPN)} {mun}" if i % 3 == 0 else f"{random.choice(SHOP)} {random.choice(SHOPN)}"
    btype = "DISTRIBUTOR" if name.startswith("Distribuidora") else "RETAILER"
    customers.append((cid, "BUSINESS", mail(name), phone(), f"Calle {random.randint(5, 40)} # {random.randint(2, 30)}-{random.randint(10, 90)}", mun, "Sucre", "ACTIVO", created()))
    businesses.append((bid, cid, name, f"{tax_seq}-{random.randint(0, 9)}", f"{random.choice(FIRST)} {random.choice(LAST)}", btype, random.choice(["Régimen simple", "Régimen ordinario"]), "ACTIVO"))
    buyer_ids.append(cid)

for i in range(18):
    cid += 1
    fn, ln = random.choice(FIRST), f"{random.choice(LAST)} {random.choice(LAST)}"
    mun = random.choice(MUNS[:12])
    customers.append((cid, "INDIVIDUAL", mail(fn + "." + ln.split()[0]), phone(), f"Carrera {random.randint(5, 30)} # {random.randint(2, 40)}-{random.randint(10, 90)}", mun, "Sucre", "ACTIVO", created()))
    individuals.append((cid, fn, ln, "CC", str(random.randint(1000000000, 1109999999))))
    buyer_ids.append(cid)

# dos clientes inactivos para pruebas
customers[-1] = customers[-1][:7] + ("INACTIVO",) + customers[-1][8:]

insert("customer", ["customer_id", "customer_type", "email", "phone", "address", "municipality", "department", "status", "created_at"], customers)
insert("individual_customer", ["customer_id", "first_name", "last_name", "document_type", "document_number"], individuals)
insert("business", ["business_id", "customer_id", "registered_name", "tax_id", "legal_representative", "business_type", "tax_regime", "status"], businesses)
insert("producer", ["producer_id", "business_id", "production_zone", "contact_name", "status"], producers)
insert("product", ["product_id", "producer_id", "product_name", "description", "unit_of_measure", "unit_weight_kg", "unit_price_cop", "status"], products)
prod = {p[0]: p for p in products}
cust = {c[0]: c for c in customers}

# ------------------------------------------------------ usuarios y RBAC
ROLES = [(1, "ADMINISTRADOR", "Administra la plataforma y la flota"),
         (2, "OPERADOR_LOGISTICO", "Registra y prepara pedidos"),
         (3, "RESPONSABLE_DESPACHO", "Asigna vehículos, conductores y rutas"),
         (4, "CONDUCTOR", "Registra entregas y novedades en ruta"),
         (5, "PRODUCTOR", "Consulta pedidos de sus productos"),
         (6, "CLIENTE", "Consulta el estado de sus pedidos")]
insert("app_role", ["role_id", "role_name", "description", "active"], [(r[0], r[1], r[2], True) for r in ROLES])
users = [
    (1, "admin.conecta", "Administrador ConectaSucre", 1), (2, "lmercado", "Laura Mercado", 2), (3, "jherrera", "Jorge Herrera", 2),
    (4, "dsalgado", "Daniela Salgado", 3), (5, "ptovar", "Pablo Tovar", 3), (6, "cond.rmontes", "Rubén Montes", 4),
    (7, "cond.esierra", "Edwin Sierra", 4), (8, "prod.betulia", "Ñameros de Betulia", 5), (9, "prod.rodeo", "Lácteos El Rodeo", 5),
    (10, "tienda1", "Supermercado El Ahorro", 6), (11, "tienda2", "Tienda La Esquina", 6), (12, "aarrieta", "Andrea Arrieta", 2),
]
insert("app_user", ["user_id", "username", "display_name", "email", "password_hash", "active", "created_at"],
       [(u[0], u[1], u[2], f"{u[1]}@conectasucre.co", "$2b$12$" + "".join(random.choice("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789./") for _ in range(53)), True, datetime(2026, 1, 5) + timedelta(days=u[0])) for u in users])
insert("user_role", ["user_id", "role_id", "assigned_at"], [(u[0], u[3], datetime(2026, 1, 6) + timedelta(days=u[0])) for u in users])
RES = ["orders", "order_item", "dispatch", "delivery", "operational_event", "vehicle", "driver", "route", "customer", "product"]
perms, pmap, pnum = [], {}, 0
for r in RES:
    for a in ["SELECT", "INSERT", "UPDATE", "DELETE"]:
        pnum += 1
        perms.append((pnum, r, a, f"Permite {a} sobre {r}"))
        pmap[(r, a)] = pnum
insert("permission", ["permission_id", "resource_name", "action_name", "description"], perms)
rp = set()
for (r, a), p in pmap.items():
    rp.add((1, p))  # administrador: todo
for r in ["orders", "order_item", "customer", "product"]:
    for a in ["SELECT", "INSERT", "UPDATE"]:
        rp.add((2, pmap[(r, a)]))
for r in ["dispatch", "delivery"]:
    for a in ["SELECT", "INSERT", "UPDATE"]:
        rp.add((3, pmap[(r, a)]))
for r in ["orders", "vehicle", "driver", "route"]:
    rp.add((3, pmap[(r, "SELECT")]))
for r in ["delivery", "operational_event"]:
    rp.add((4, pmap[(r, "INSERT")])); rp.add((4, pmap[(r, "SELECT")]))
rp.add((4, pmap[("dispatch", "SELECT")]))
for r in ["orders", "product"]:
    rp.add((5, pmap[(r, "SELECT")]))
for r in ["orders", "dispatch", "delivery"]:
    rp.add((6, pmap[(r, "SELECT")]))
insert("role_permission", ["role_id", "permission_id"], sorted(rp))

# ------------------------------------------------------ bodegas/inventario
whs = [(1, "Bodega Central Sincelejo", "Troncal de Occidente km 2, salida a Corozal", "Sincelejo", "ACTIVO"),
       (2, "Centro de Acopio Corozal", "Calle 30 # 24-15", "Corozal", "ACTIVO"),
       (3, "Centro de Acopio San Marcos", "Vía a Majagual km 1", "San Marcos", "ACTIVO")]
insert("warehouse", ["warehouse_id", "warehouse_name", "address", "municipality", "status"], whs)
inv, mov, mid = [], [], 0
for w in whs:
    for p in products:
        on = random.randint(20, 400) if w[0] == 1 else random.randint(0, 120)
        res = min(on, random.choice([0, 0, 0, random.randint(1, 15)]))
        inv.append((w[0], p[0], float(on), float(res), float(random.choice([10, 20, 30]))))
        if on > 0:
            mid += 1
            mov.append((mid, w[0], p[0], random.choice([2, 3, 12]), "RECEIPT", float(on + random.randint(5, 40)), datetime(2026, 5, 20) + timedelta(days=random.randint(0, 10), hours=random.randint(7, 17)), "Ingreso inicial de inventario"))
insert("inventory", ["warehouse_id", "product_id", "quantity_on_hand", "quantity_reserved", "reorder_level"], inv)
for m in list(mov)[:60]:
    mid += 1
    mov.append((mid, m[1], m[2], random.choice([2, 3]), "DISPATCH", -float(random.randint(1, 5)), m[6] + timedelta(days=random.randint(5, 150)), "Salida por despacho"))
insert("stock_movement", ["movement_id", "warehouse_id", "product_id", "user_id", "movement_type", "quantity_change", "occurred_at", "reference_note"], mov)

# ------------------------------------------------------ transporte
carriers = [(1, "Transportes Sabaneros S.A.S.", "901234561-3", "6052801122", "contacto@sabaneros.co", "ACTIVO"),
            (2, "Logística Golfo de Morrosquillo Ltda.", "900876542-1", "6052883344", "operaciones@logolfo.co", "ACTIVO"),
            (3, "Carga Montes de María S.A.S.", "901556789-0", "6052795566", "despachos@cargamontes.co", "ACTIVO"),
            (4, "Expreso La Mojana S.A.S.", "900334455-7", "6052957788", "info@expresomojana.co", "ACTIVO")]
insert("carrier", ["carrier_id", "legal_name", "tax_id", "phone", "email", "status"], carriers)
VT = [("CAMION_NPR", 4500.0), ("FURGON_LIGERO", 1500.0), ("CAMIONETA_ESTACAS", 1000.0), ("CAMION_TURBO", 6000.0)]
vehicles, plates = [], set()
for vid in range(1, 25):
    vt = VT[(vid - 1) % 4]
    while True:
        pl = "".join(random.choice("ABCDEFGHJKLMNPRSTUVWXYZ") for _ in range(3)) + str(random.randint(100, 999))
        if pl not in plates:
            plates.add(pl); break
    vehicles.append([vid, ((vid - 1) % 4) + 1, pl, vt[0], vt[1], "DISPONIBLE"])
drivers, docs = [], set()
for did in range(1, 29):
    while True:
        d = str(random.randint(1100000000, 1109999999))
        if d not in docs:
            docs.add(d); break
    drivers.append([did, ((did - 1) % 4) + 1, d, random.choice(FIRST[::2] + ["Rubén", "Edwin", "Wilmer", "Alberto", "Yeison"]),
                    f"{random.choice(LAST)} {random.choice(LAST)}", f"LIC-{d[-8:]}", "DISPONIBLE"])

# ------------------------------------------------------ pedidos
orders, items, disp, deliv, rets, ritems, hist, events = [], [], [], [], [], [], [], []
EVENT_TXT = {
    "RETRASO": ["Retraso por congestión en la entrada a Sincelejo por la Troncal de Occidente",
                "El camión salió tarde de la bodega central por demora en el cargue",
                "Demora en la ruta por trabajos de pavimentación con paso a un solo carril",
                "Cliente pidió reprogramar la hora de recibo para la tarde",
                "Espera prolongada en el punto de entrega porque el almacén estaba cerrado"],
    "BLOQUEO_VIA": ["Bloqueo de la vía por manifestación de la comunidad, se esperó cerca de tres horas",
                    "Vía cerrada por protesta de mototaxistas en la entrada del municipio",
                    "Paso restringido por derrumbe parcial en la carretera, se habilitó un carril tras varias horas",
                    "Cierre temporal de la vía por accidente de otro vehículo"],
    "FALLA_MECANICA": ["Camión varado por calentamiento de motor subiendo a los Montes de María",
                       "Falla en el sistema de refrigeración del radiador, se detuvo para reparación",
                       "Pinchazo de llanta trasera, se cambió con el repuesto y se continuó",
                       "Problema eléctrico en el vehículo, no encendía después de la parada",
                       "Se recalentaron los frenos en la bajada y hubo que esperar a que enfriaran"],
    "CLIMA": ["Aguacero fuerte con poca visibilidad, se redujo la velocidad",
              "Inundación en la vía de La Mojana por creciente del río, el paso estuvo lento",
              "Lluvias intensas dejaron el camino destapado en mal estado",
              "Tormenta eléctrica obligó a detener el vehículo por seguridad"],
    "DIFICULTAD_ACCESO": ["No se pudo entrar a la vereda porque el camino destapado estaba enlodado",
                          "La dirección de entrega no coincidía y el destinatario no contestaba",
                          "Calle cerrada por evento del barrio, se entregó a una cuadra",
                          "El puente de madera de la vereda no soporta el peso del camión"],
    "PASO_PEAJE": ["Paso por peaje de la Troncal de Occidente sin novedad",
                   "Registro de paso por peaje en ruta larga hacia La Mojana",
                   "Paso por peaje con fila de vehículos de carga"],
    "CAMBIO_RUTA": ["Cambio de ruta por cierre de la vía principal, se tomó la variante",
                    "Se desvió por carretera alterna para evitar un bloqueo"],
    "DEVOLUCION_PARCIAL": ["Devolución parcial de mercancía por empaque mojado, el cliente firmó el recibido",
                           "El cliente devolvió parte del pedido porque llegó golpeado",
                           "Se devolvieron cajas que no cumplían la calidad pedida",
                           "Devolución de producto refrigerado que llegó caliente"],
    "ACCIDENTE": ["Choque leve con una motocicleta en zona urbana, sin heridos",
                  "Raspón con otro vehículo al parquear, se levantó informe"],
}
OPS = [2, 3, 4, 5, 12]
start = datetime(2026, 6, 1, 7)
end = datetime(2026, 11, 22, 18)
N = 262
cut0 = datetime(2026, 11, 16, 18)
order_dates = sorted([start + timedelta(seconds=random.randint(0, int((cut0 - start).total_seconds()))) for _ in range(N - 42)] +
                     [datetime(2026, 11, 17, 7) + timedelta(seconds=random.randint(0, int((end - datetime(2026, 11, 17, 7)).total_seconds()))) for _ in range(42)])
order_dates = [d.replace(hour=random.randint(7, 17), minute=random.choice([0, 10, 15, 20, 30, 40, 45, 50])) for d in order_dates]
order_dates.sort()
cut = datetime(2026, 11, 17)
recent_status = ["PENDIENTE"] * 10 + ["CONFIRMADO"] * 10 + ["EN_PREPARACION"] * 8 + ["ASIGNADO"] * 6 + ["EN_TRANSITO"] * 8
random.shuffle(recent_status)
recent_idx = 0
busy_vehicles, busy_drivers = set(), set()
dsp_id = dlv_id = ret_id = rit_id = hist_id = ev_id = 0
nosql_docs = []

def hadd(oid, prev, new, at, reason=None):
    global hist_id
    hist_id += 1
    hist.append((hist_id, oid, random.choice(OPS), prev, new, at, reason))

def add_event(kind, when, minutes, dispatch=None, route=None, delivery=None, extra=None):
    global ev_id
    ev_id += 1
    txt = random.choice(EVENT_TXT[kind])
    doc = f"evt-{ev_id:06d}"
    events.append((ev_id, dispatch, route, delivery, when, kind, txt, minutes, doc))
    nosql_docs.append({"event_id": ev_id, "doc": doc, "type": kind, "when": when.isoformat(), "minutes": minutes,
                       "dispatch_id": dispatch, "route_id": route, "delivery_id": delivery, "text": txt, "extra": extra or {}})

for idx, odt in enumerate(order_dates):
    oid = idx + 1
    c = cust[random.choice(buyer_ids[:-1])]  # el último cliente está INACTIVO
    mun = c[5]
    rt = route_by_mun[mun]
    km = rt[4]
    # productos del pedido
    lines, total_w = [], 0.0
    for p in random.sample(products, random.randint(1, 4)):
        w = p[5]
        qty = random.randint(1, 12) if w >= 20 else random.randint(2, 40)
        lines.append((oid, p[0], float(qty), p[6], round(qty * w, 3)))
        total_w += qty * w
    # limitar peso a la flota (máximo 6000 kg)
    while total_w > 5800:
        o, p_, qty, pr, lw = lines[0]
        qty = max(1.0, qty // 2)
        total_w -= lw - qty * prod[p_][5]
        lines[0] = (o, p_, qty, pr, round(qty * prod[p_][5], 3))
    items.extend(lines)
    promised = (odt + timedelta(days=2 if km < 60 else 3 if km < 150 else 5)).date()
    if odt >= cut:
        status = recent_status[recent_idx] if recent_idx < len(recent_status) else "PENDIENTE"
        recent_idx += 1
    else:
        status = "CANCELADO" if random.random() < 0.07 else "ENTREGADO"
    orders.append([oid, c[0], f"CS-2026-{oid:05d}", odt, promised, c[4], mun, status, None])
    hadd(oid, None, "PENDIENTE", odt, "Pedido registrado")
    if status == "PENDIENTE":
        continue
    hadd(oid, "PENDIENTE", "CONFIRMADO", odt + timedelta(hours=1), "Pedido confirmado con el cliente")
    if status == "CONFIRMADO":
        continue
    if status == "CANCELADO" and random.random() < 0.5:
        hadd(oid, "CONFIRMADO", "CANCELADO", odt + timedelta(hours=5), "Cliente canceló el pedido")
        orders[-1][8] = "Cancelado por el cliente antes de preparación"
        continue
    hadd(oid, "CONFIRMADO", "EN_PREPARACION", odt + timedelta(hours=2), "Alistamiento en bodega central")
    if status == "EN_PREPARACION":
        continue
    # despacho
    assigned = odt + timedelta(hours=random.randint(3, 20))
    active = status in ("ASIGNADO", "EN_TRANSITO")
    cand_v = [v for v in vehicles if v[4] >= total_w and (not active or v[0] not in busy_vehicles) and v[0] <= 22]
    v = random.choice(cand_v)
    cand_d = [d for d in drivers if d[1] == v[1] and (not active or d[0] not in busy_drivers) and d[0] <= 26]
    d = random.choice(cand_d)
    if active:
        busy_vehicles.add(v[0]); busy_drivers.add(d[0])
        v[5] = "EN_RUTA"; d[6] = "EN_RUTA"
    dep = assigned + timedelta(hours=random.randint(1, 4)) if status != "ASIGNADO" else None
    freight = round(30000 + km * 1500 + total_w * 60, -2)
    dsp_id += 1
    dstat = {"ASIGNADO": "ASIGNADO", "EN_TRANSITO": "EN_TRANSITO", "ENTREGADO": "ENTREGADO", "CANCELADO": "CANCELADO"}[status]
    if status == "CANCELADO":
        dep = None
    disp.append((dsp_id, oid, v[0], d[0], rt[0], assigned, dep, dstat, round(total_w, 3), float(freight)))
    hadd(oid, "EN_PREPARACION", "ASIGNADO", assigned, f"Asignado al vehículo {v[2]}")
    if status == "CANCELADO":
        hadd(oid, "ASIGNADO", "CANCELADO", assigned + timedelta(hours=2), "Cancelado por falta de pago antes de la salida")
        orders[-1][8] = "Cancelado después de la asignación"
        continue
    if status == "ASIGNADO":
        continue
    hadd(oid, "ASIGNADO", "EN_TRANSITO", dep, "Salida de bodega central")
    if km >= 100 and random.random() < 0.7:
        add_event("PASO_PEAJE", dep + timedelta(minutes=50), 5, dispatch=dsp_id, extra={"valor_peaje_cop": random.choice([12900, 13800, 15200])})
    if status == "EN_TRANSITO":
        continue
    # entrega
    travel = timedelta(hours=km / 38 + random.uniform(0.5, 2.5))
    late = random.random() < 0.2
    if late:
        delivered = datetime.combine(promised, datetime.min.time()) + timedelta(days=random.randint(1, 3), hours=random.randint(8, 17))
        if delivered < dep:
            delivered = dep + travel + timedelta(days=1)
        minutes = int((delivered - (dep + travel)).total_seconds() // 60)
        kind = random.choice(["RETRASO", "BLOQUEO_VIA", "FALLA_MECANICA", "CLIMA", "CAMBIO_RUTA"])
        if mun in ("Majagual", "Guaranda", "San Marcos", "San Benito Abad") and random.random() < 0.5:
            kind = "CLIMA"
        add_event(kind, dep + travel * 0.6, minutes, dispatch=dsp_id,
                  extra={"evidencia_foto": kind == "FALLA_MECANICA", "demora_estimada_min": minutes})
    else:
        delivered = dep + travel
        if delivered.date() > promised:
            delivered = datetime.combine(promised, datetime.min.time()) + timedelta(hours=17)
            if delivered < dep:
                delivered = dep + timedelta(hours=1)
    # intento fallido previo (1:N dispatch-delivery)
    if random.random() < 0.03:
        dlv_id += 1
        fail_at = dep + travel
        deliv.append((dlv_id, dsp_id, fail_at, 0.0, "FALLIDO", None, "Destinatario ausente, se reprograma"))
        add_event("DIFICULTAD_ACCESO", fail_at, 120, delivery=dlv_id)
        if delivered <= fail_at:
            delivered = fail_at + timedelta(days=1)
    partial = random.random() < 0.1
    dlv_id += 1
    if partial:
        o, p_, qty, pr, lw = random.choice(lines)
        rq = max(1.0, float(int(qty * random.uniform(0.2, 0.5))))
        if rq >= qty:
            rq = qty - 1 if qty > 1 else None
        if rq:
            w_ret = rq * prod[p_][5]
            deliv.append((dlv_id, dsp_id, delivered, round(total_w - w_ret, 3), "PARCIAL", f"{random.choice(FIRST)} {random.choice(LAST)}", "Entrega parcial con devolución"))
            ret_id += 1
            reason = random.choice(["Empaque mojado por lluvia", "Producto golpeado en el transporte", "Cliente rechazó por calidad",
                                    "Cantidad no solicitada por el cliente", "Producto con temperatura inadecuada"])
            rets.append((ret_id, dlv_id, delivered + timedelta(hours=1), reason, random.choice(["REPORTADA", "RECIBIDA", "RESUELTA"])))
            rit_id += 1
            ritems.append((rit_id, ret_id, o, p_, rq, reason))
            add_event("DEVOLUCION_PARCIAL", delivered + timedelta(minutes=30), 30, delivery=dlv_id,
                      extra={"motivo": reason, "firma_recibido": True, "cantidad_devuelta": rq})
        else:
            partial = False
    if not partial:
        deliv.append((dlv_id, dsp_id, delivered, round(total_w, 3), "ENTREGADO", f"{random.choice(FIRST)} {random.choice(LAST)}", None))
    hadd(oid, "EN_TRANSITO", "ENTREGADO", delivered, "Entrega confirmada")

# novedades a nivel de ruta
for _ in range(22):
    rt = random.choice(routes[8:])
    kind = random.choice(["BLOQUEO_VIA", "CLIMA", "DIFICULTAD_ACCESO", "CAMBIO_RUTA"])
    when = start + timedelta(days=random.randint(0, 170), hours=random.randint(6, 18))
    add_event(kind, when, random.choice([30, 60, 90, 120, 180, 240]), route=rt[0], extra={"afecta_ruta": rt[1]})

# vehículos/conductores fuera de operación (no asignados a despachos activos)
vehicles[22][5] = "EN_MANTENIMIENTO"; vehicles[23][5] = "FUERA_DE_SERVICIO"
drivers[26][6] = "INACTIVO"

insert("vehicle", ["vehicle_id", "carrier_id", "plate", "vehicle_type", "capacity_kg", "vehicle_status"], [tuple(v) for v in vehicles])
insert("driver", ["driver_id", "carrier_id", "document_number", "first_name", "last_name", "license_number", "driver_status"], [tuple(d) for d in drivers])
insert("orders", ["order_id", "customer_id", "order_number", "ordered_at", "promised_delivery_date", "destination_address", "destination_municipality", "order_status", "notes"], [tuple(o) for o in orders])
insert("order_item", ["order_id", "product_id", "quantity", "unit_price_cop", "line_weight_kg"], items)
insert("order_status_history", ["history_id", "order_id", "changed_by_user_id", "previous_status", "new_status", "changed_at", "reason"], hist)
insert("dispatch", ["dispatch_id", "order_id", "vehicle_id", "driver_id", "route_id", "assigned_at", "departure_at", "dispatch_status", "cargo_weight_kg", "freight_rate_cop"], disp)
insert("delivery", ["delivery_id", "dispatch_id", "delivered_at", "delivered_weight_kg", "delivery_status", "received_by", "notes"], deliv)
insert("delivery_return", ["return_id", "delivery_id", "returned_at", "return_reason", "return_status"], rets)
insert("return_item", ["return_item_id", "return_id", "order_id", "product_id", "quantity_returned", "condition_note"], ritems)
events.sort(key=lambda e: e[0])
insert("operational_event", ["event_id", "dispatch_id", "route_id", "delivery_id", "occurred_at", "event_type", "description", "delay_minutes", "nosql_document_id"], events)

header = """
-- ---------------------------------------------------------------------
-- 4. DATASET SINTÉTICO
-- ---------------------------------------------------------------------
-- Datos ficticios pero coherentes con el contexto de Sucre, generados con
-- semilla fija (tools/generar_datos.py). Fechas entre junio y noviembre
-- de 2026. Los estados de pedidos, despachos, entregas, vehículos y
-- conductores son consistentes entre sí:
--   * Pedidos ENTREGADO tienen despacho ENTREGADO y al menos una entrega.
--   * Pedidos EN_TRANSITO / ASIGNADO tienen vehículo y conductor EN_RUTA.
--   * Pedidos PENDIENTE / CONFIRMADO / EN_PREPARACION aún no tienen despacho.
--   * El peso del despacho nunca supera la capacidad del vehículo.
SET NAMES utf8mb4;
START TRANSACTION;
"""
footer = "\nCOMMIT;\n"
(OUT / "01b_datos.sql").write_text(header + "\n\n".join(blocks) + footer, encoding="utf-8")
(OUT / "eventos.json").write_text(json.dumps(nosql_docs, ensure_ascii=False, indent=1), encoding="utf-8")
print(json.dumps(counts, indent=1))
print("estados:", {s: sum(1 for o in orders if o[7] == s) for s in set(o[7] for o in orders)})
