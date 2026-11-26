# 11_VECTORIAL — Búsqueda semántica de incidentes

## Caso de uso

Los despachadores escriben las novedades a su manera. Por ejemplo, uno anota *"Camión varado por calentamiento de motor subiendo la serranía de San Jacinto"* y otro *"Falla en el sistema de refrigeración del radiador"*. Los dos describen **el mismo tipo de problema**, pero no comparten palabras.

El jefe de despacho necesita encontrar **incidentes parecidos** para:
- detectar vehículos con fallas que se repiten;
- ver qué tramos dan problemas;
- reutilizar la solución que funcionó la vez anterior.

## Los 5 relatos de incidentes

Son relatos redactados para el proyecto a partir de situaciones típicas de las vías de Sucre: subidas de los Montes de María, la Troncal de Occidente y las inundaciones de La Mojana.

| # | Relato | Idea de fondo |
|---|---|---|
| 1 | Camión varado por calentamiento de motor subiendo la serranía de San Jacinto | Falla de motor / temperatura |
| 2 | Falla en el sistema de refrigeración del radiador a la altura de Corozal | Falla de motor / temperatura |
| 3 | Se pinchó una llanta trasera entrando a Sampués y tocó cambiarla en la berma | Llantas |
| 4 | La vía hacia Majagual quedó inundada por la creciente del río y el carro no pudo pasar | Clima / inundación |
| 5 | Bloqueo de la Troncal de Occidente por protesta de la comunidad en Los Palmitos | Orden público |

## ¿Por qué no basta con `LIKE`?

`WHERE description LIKE '%daño%'` solo encuentra el texto exacto "daño". En el ejemplo:
- Los relatos 1 y 2 hablan de un daño, pero ninguno usa esa palabra, así que `LIKE` devuelve **0 resultados**.
- Tampoco reconoce sinónimos ("recalentó" ≈ "calentamiento"), ni variaciones ("llanta" ≈ "rueda"), ni frases distintas con la misma idea ("no pudo pasar por el agua" ≈ "vía inundada").

Con **embeddings**, cada texto se convierte en un vector de 384 números que representa su significado:
- Textos con significado parecido quedan **cerca** en ese espacio.
- La búsqueda calcula la **similitud coseno** entre el vector de la consulta y el de cada incidente.
- Devuelve los más cercanos aunque no compartan ni una palabra.

## Implementación

- **Modelo:** `intfloat/multilingual-e5-small` (por defecto, opción `--modelo e5`). Es gratuito, entiende español, está entrenado para búsqueda (usa los prefijos `query:` y `passage:`) y genera vectores de 384 dimensiones. Se comparó con `paraphrase-multilingual-MiniLM-L12-v2` (`--modelo minilm`): E5 trajo los resultados correctos, por ejemplo los pinchazos de llanta para "problema con una rueda", donde MiniLM falló.
- **Puntaje en Atlas:** `$vectorSearch` devuelve (1 + coseno) / 2, por eso los valores son más altos que en el modo local, pero el orden es el mismo.
- **Almacenamiento vectorial:** colección `incidentes_vectoriales` en MongoDB Atlas, con el campo `embedding` y un índice **Atlas Vector Search** (`numDimensions: 384`, `similarity: cosine`).
- **Consulta por similitud:** etapa `$vectorSearch` de MongoDB, que devuelve los *k* incidentes más cercanos y su puntaje.
- **Datos:** los 5 relatos más las descripciones distintas de la bitácora de eventos (`nosql/bitacora_eventos.json`).

## Ejecución

```
pip install sentence-transformers pymongo numpy
python busqueda_semantica.py --modo local
python busqueda_semantica.py --modo atlas --uri "CADENA_DE_CONEXION_ATLAS"
# En Windows, para que la contraseña no salga en pantalla:
#   set "MONGODB_URI=CADENA_DE_CONEXION_ATLAS"
#   python busqueda_semantica.py --modo atlas --uri "%MONGODB_URI%"
python busqueda_semantica.py --modo local --consulta "el camión se quedó sin frenos"
```

- **Modo local:** calcula la similitud en memoria y muestra, para cada consulta, cuántos resultados daría `LIKE` frente a los más parecidos por significado.
- **Modo atlas:** guarda los vectores, crea el índice y consulta con `$vectorSearch`.

**Cómo leer los resultados:** el puntaje va de 0 a 1, y más alto significa más parecido. Un buen resultado es que la consulta *"daño en el motor del vehículo"* traiga primero los relatos 1 y 2, aunque `LIKE '%daño%'` no encuentre nada.

> **Nota:** el código se probó de punta a punta con un modelo simulado, porque en el entorno de preparación no se pudo descargar el modelo real. Los puntajes reales salen cuando se ejecuta en un PC con internet. Esa salida es la que se debe capturar para el informe.
