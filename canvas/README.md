# Canvas

Pendiente: el piloto es USMP (cuenta 32 → universidades 10001 y 10002).

Diferencias con Brightspace que hay que resolver en el diseño:
- **Canvas (CDP) se descarga completo cada día**, no como diferencial. `Temp` trae una foto completa de la cuenta. `Hist` puede guardar solo los cambios (comparando la foto con la última versión) o la foto por fecha.
- Los procesos de `common/` (por ejemplo `Shiny.CargaCursoAcademicoLMS`) necesitan una rama Canvas para obtener periodo (`term`) y fecha UTC del curso. Hoy solo aceptan Brightspace y fallan con `THROW 50010` para otras plataformas.
- Las mismas convenciones: tablas `Temp.Canvas*`, procesos `Hist.CargaCanvasXxx` y `Dim.CargaCursoLMSCanvas`.
