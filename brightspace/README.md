# Brightspace

## Cómo llega la data

- **Brightspace Data Sets (BDS)** entrega **diferenciales diarios**. La extracción de cada día queda en `AP_Staged_Zone/LMS/Brightspace/<dataset>/<carpeta>/<cuenta>/`, un parquet por día, y ahí solo se conservan los últimos días (alrededor de una semana).
- `AP_Curated_Zone` acumula todos los diferenciales desde un archivo `*_histórico.parquet` inicial. Hoy las External Tables `ExternalTable.StagedZone_LMS_Brightspace_*` de UTB apuntan a **Curated**, aunque su nombre diga Staged.
- **Regla del repo:**
  - el proceso diario lee el diferencial de **Staged**;
  - **Curated** solo se usa para el backfill de una cuenta al migrarla.

Como cada día llega solo lo que cambió:
- `Hist.*` **acumula**: versiones de cada unidad de organización y relaciones del árbol.
- `Dim` y `Shiny` se **recalculan desde Hist** para toda la cuenta. No dependen de que un curso venga en el diferencial del día.
- Un día sin cambios deja `Temp` vacía para la cuenta. No es un error: los procesos terminan con 0 cambios.

## Jerarquía sin CASE

Los procesos viejos clasificaban las unidades de organización con `CASE` por nombre de tipo (`'Periodo','Semester','Cuatrimestre'`, `'Area que Administra'`…). Esos `CASE` tenían nombres sin acento que no coincidían con los reales y dejaban la jerarquía, y a veces la universidad o la clave de materia, en NULL.

Ahora cada cuenta declara sus tipos en `Shiny.JerarquiaOrgUnitLMS` (ver `cuentas/21_UTB.sql`). Lo que no está declarado no se usa.

## Objetos

| Tipo | Objeto | Descripción |
|---|---|---|
| Paso | `Temp.BrightspaceOrgUnit` | Unidades de organización del día |
| Paso | `Temp.BrightspaceOrgUnitDescendiente` | Relaciones del árbol del día |
| Historia | `Hist.BrightspaceOrgUnit` | Todas las versiones de cada OrgUnit, en UTC |
| Historia | `Hist.BrightspaceOrgUnitDescendiente` | Árbol acumulado |
| Configuración | `Shiny.JerarquiaOrgUnitLMS` | Qué tipo de unidad es periodo, carrera, facultad, etc. en cada cuenta |
| Proceso | `Hist.CargaBrightspaceOrgUnit` | Carga las versiones nuevas |
| Proceso | `Hist.CargaBrightspaceOrgUnitDescendiente` | Carga las relaciones nuevas del árbol |
| Proceso | `Dim.CargaCursoLMSBrightspace` | Carga `Dim.CursoLMS_V2` con los Course Offerings de la cuenta |
