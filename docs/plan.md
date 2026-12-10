# Plan – Reingeniería de Datos LMS

> Actualizado: 2026-12-09 · Base: `Contexto.MD`, inventario de `Universidades/` (20 carpetas, 710 queries en `SQL/`), Data Factory productivo (corridas del 25-nov al 8-dic).
> Reproducible: `python utils/analisis_variacion.py` regenera `Analisis/matriz_variacion.tsv`.

---

## 1. Lo que dicen los datos hoy

### 1.1 Cuentas LMS reales: plataforma + cuenta → universidades

La llave de origen es **Plataforma + Cuenta**, no el acrónimo (`ANAHUAC` existe en Canvas y en Brightspace). Además, varias universidades que no tienen carpeta propia **sí se cargan, escondidas dentro de las queries de otra** mediante variables fijas (`@UDLALic = 51`, `@AnahuacMaster = 52`, etc.):

| Plataforma | Cuenta | Universidades con carpeta | Universidades "escondidas" en sus queries | Orquestador ADF |
|---|---|---|---|---|
| Canvas | UVA | 13 | **49** (`@universityUVAUDLA`), **52** (`@AnahuacMaster`) | `360040_UVA` |
| Canvas | ANAHUAC | 8 | | `360030_Anahuac` |
| Canvas | PUCMM | 20 | | `360070_PUCMM` |
| Canvas | UDEM | 47 | **48** (`@UDEMDiplomados`) | `360080_UDEM` |
| Canvas | UNAPEC | 16, 22 | | `360050_UNAPEC` |
| Canvas | USMP | 10001, 10002 | | `360010_USMP` |
| Canvas | UIC | 5 (descargada; falta revisar si la 21 va escondida) | | `360020_UIC`: corre todos los días |
| Brightspace | UDLA | 19, 24 | **51** (`@UDLALic`, 15 queries de la 24) | `pgroup1_udla_dip_mae` |
| Brightspace | ANAHUAC | 25 | | `pgroup4_anahuac_ing` |
| Brightspace | CESUN | 27 | | `pgroup2_cesun_lic_pos`: **sin corridas en 14 días** |
| Brightspace | ULATINA | 33 | **50** (`@UlatinaMaestrias`) | `pgroup6_ulatina_mae` |
| Brightspace | UPB | 38, 45 | | `pgroup7_upb_mae_esp` |
| Brightspace | UNIBE | 39, 46 | | `pgroup8_unibe_lic_mae` |
| Brightspace | UTB | 41, 42, 43 | | `pgroup9_utb_dip_pre_pos` |

Sin corridas en 14 días (triggers apagados, coincide con lo que se excluyó): Canvas `UC` (Continental 18), Brightspace `UFT` (29), `Javeriana` (28), `CESUN` (27). La carpeta de CESUN sí existe aunque su orquestador no corre. Hay que confirmar si sigue activa.

**Hoy: 13 cuentas activas → 24 universidades (20 con carpeta + 4 escondidas) + UIC.**

### 1.2 Matriz plantilla vs. excepción (`Analisis/matriz_variacion.tsv`)

Normalizando parámetros (UniversidadId, acrónimo, carpeta del lake, timezone, comentarios y espacios):

| Plataforma | Queries | Variantes de lógica reales |
|---|---|---|
| Brightspace | 408 | 189 |
| Canvas | 276 | 197 |
| AP Manager | 26 | 11 |

Lectura por tabla:

- **Ya son plantilla (1–2 variantes): se convierten directo en un SP genérico.** Brightspace `DimRespuesta`, `FactMensajesLMS`, `HistLMS_*_OrgUnitDescendent`, `DimEncuesta`, `DimRolLMS`, `DimTiposActividades`, `DimTiposTareas`, `HistLMS_*_QuestionLibrary`, `Sections`, `SectionUsers` y `TempUsuariosConMaterias`. Canvas `ShinyEncuestaStatistics`, `DimRecursoExterno` y `DimTiposTareas`. La segunda variante casi siempre es UTB (41/42/43), por tu reingeniería parcial.
- **Varían por reglas de negocio (3–7 variantes):** Brightspace `DimCursoLMS`, `DimTarea`, `DimUsuarioLMS`, `FactSesionLMS` y `FactTareasLMS`. Canvas `DimTarea`, `DimUsuarioLMS` y `Temp*`. Aquí está el catálogo de reglas a extraer.
- **Una variante por universidad (8–12):** Brightspace `DimCicloLMS`, `DimProfesor`, las `Fact*Encuesta*`, `FactInscripcionLMS`, `HistLMS_*_Users`, `UserEnrollments`, `OrgUnit` y `Courses`. En Canvas, **todas las Facts** (`FactInscripcion`, `FactSesion` y `FactEncuesta*`) y `ConsPregunta/Respuesta`. Varias diferencias son sólo de formato que el normalizador no alcanza (saltos de línea dentro de expresiones) y otras son ruido, como `CASE` con IDs de otras universidades (p. ej. `DimCicloLMS` 38 vs 45 sólo difiere en `when 46 then 'no aplica'`). Requiere revisión manual con `--diff`.

### 1.3 Bugs confirmados

1. **`DimProfesor` (Brightspace) calcula la versión vigente del usuario contra `StagedZone_LMS_Brightspace_Usuarios_UFT`** en las 12 universidades Brightspace, aunque los otros dos joins de la plantilla ya usan `<UniversityAcronym>`. Ejemplo: `UDLA/19_UDLA/SQL/Brightspace/SourceQuery1/2789_19_DimProfesor.sql`, líneas 33–37. **Impacto medido en Synapse:** el subquery da NULL para cualquier usuario que no esté en UFT, así que `Dim.Profesor` **no ha cargado ninguna fila de Brightspace desde 2022**: sólo tiene 50 de UFT (29), con la última alta el 2022-06-07, más 3,502 filas legacy con UniversidadId NULL. Nada en Synapse la consume, salvo la vista huérfana `Dim.ProfesorW`, que además hace join por `UsuarioLMSId`, que Brightspace carga en NULL. Fix preparado en `Fixes/fix_dimprofesor_brightspace_uft.sql` (reemplazar por `Usuarios_<UniversityAcronym>`). La misma query trae `CASE ins.universityid WHEN 13 ... WHEN 26 ... WHEN 29`, reglas de otras universidades copiadas.
3. **`Shiny.CursoAcademicoLMS` ya está en producción y duplica filas en el cubo.** La leen `vw_LMSCurso`, `vw_LMSInscripcion` (con `ActivoAPM = 1`), `vw_LMSEncuesta*` y `vw_Materia` (los archivos de `VistasCubo/` son versiones anteriores a este cambio). Tiene 92,265 filas con los IDs de la `Dim.CursoLMS` actual, pero **2,253 cursos tienen más de una fila activa**: la mayoría son filas idénticas, 399 cambian de ciclo y 51 de profesor. Como `vw_LMSInscripcion` la une sólo por `CursoLMSId`, **~28,442 inscripciones se multiplican**. Concentrado en 26 (1,066 cursos), 13 (458), 49 (312), 8 (221) y 5 (128). Se corrige dejando una fila por `CursoLMSId + UniversidadId` (es el grano declarado en `ShinyCursoAcademicoLMS.sql`).
2. **Universidades escondidas (48–52)**: su carga depende de que la query de otra universidad se ejecute bien. Ninguna está en el inventario de `apControl` como objeto propio.

### 1.4 Línea base de tiempos (Data Factory, últimos 7–14 días, hora local UTC-6)

| Orquestador | Inicio | Duración típica | Fallos |
|---|---|---|---|
| Canvas USMP | 00:30 | **~2 h 30 m** (2:01–2:52) | |
| Canvas UIC | 00:30 | ~2 h 12 m | |
| Canvas UVA | 00:30 | ~1 h 56 m | |
| Canvas UNAPEC | 01:15 | ~1 h 40 m | |
| Canvas UDEM | 01:15 | ~1 h 16 m | |
| Canvas Anahuac | 02:30 | ~1 h 03 m | 1 (6-dic, *token has expired*) |
| Canvas PUCMM | 02:30 | ~38 m | 1 (6-dic, *ObjectNotFound* en CDP) |
| Brightspace Anahuac Ing | **15:15** | ~25 m | |
| Brightspace ULATINA | **17:30** | ~27 m | |
| Brightspace UDLA | 18:00 | ~57 m | |
| Brightspace UPB | 22:15 | ~53 m | |
| Brightspace UNIBE | 22:30 | ~39 m | |
| Brightspace UTB | 23:20 | ~55 m | |

- **~15.5 h de pipeline al día** (Canvas ~11.3 h, Brightspace ~4.3 h).
- Canvas lanza 4 orquestadores a la vez a las 00:30 y todos terminan entre 02:00 y 03:30: compiten por el mismo pool de Synapse.
- Brightspace se reparte de 15:15 a 00:20. Los grupos de 15:15 y 17:30 **no pueden tener día cerrado** por diseño. La extracción BDS (`ppln_dl_rz_lms_brightspace_210020_main_extractdata`) dura sólo ~7 min. **El costo está en la carga al DW, no en la API.**

### 1.5 Mapa de consumo (Synapse `sys.sql_modules` + `VistasCubo/`)

| Consumidor | Tipo | Lee |
|---|---|---|
| `Dim.vw_LMSCurso`, `vw_LMSGrupo`, `vw_LMSUsuario`, `vw_LMSProfesor`, `vw_LMSPregunta`, `vw_LMSRespuesta`, `vw_LMSRol`, `vw_LMSTarea`, `vw_LMSTipoActividad`, `vw_LMSRecursoExterno` | Cubo | Dims |
| `Fact.vw_LMSInscripcion`, `vw_LMSSesion`, `vw_LMSEncuesta`, `vw_LMSEncuestaComentario`, `vw_LMSEncuestaParticipante` | Cubo | Facts + `Fact.Leads` |
| **`Fact.vw_LMSTarea`, `Fact.vw_Materia`, `Vw.EncuestaLMS`** | Cubo/otros. **No venían en `VistasCubo/`.** | Tarea; Inscripción + Curso; Encuesta |
| `Vw.ReporteActividadLMS`, `Vw.ReporteEmblueTareasLMS`, **`Vw.ReporteTareaLMS`** | Correo | **Tablas base directo**: `Fact.InscripcionLMS`, `SesionLMS`, `TareaLMS`, `Dim.CursoLMS`, `Dim.RolesLMS` |
| **SP `Fact.LMSTareasEntregadas`** | Proceso | `Fact.TareaLMS` |

Conclusiones:
- **Sí se consumen:** Curso, Usuario (el profesor sale de `Dim.UsuarioLMS.EsProfesor`, **no** de `Dim.Profesor`), Grupo, Inscripción, Sesión, Tarea, Encuesta (+Participante y Comentario), Pregunta, Respuesta, Rol, TipoActividad, TipoTarea y RecursoExterno.
- **Ningún objeto SQL los lee** (candidatos a eliminar; falta confirmar que la app Shiny no los usa): `Dim.Profesor`, `Fact.MensajesLMS`, Foros (`ForoLMS`, `ForoPublicacionLMS`, `ForoNotaLMS`), `Dim.CicloLMS` (sólo da `CicloLMSIdOrigen` a `vw_LMSCurso`), `Cons*` y `Temp*`.
- `vw_LMSCurso` publica `UniversidadId`, Materia, Ciclo, Carrera, Facultad y Escuela: el leg V2 de la vista **tiene que unir `Shiny.CursoAcademicoLMS`**, porque `Dim.CursoLMS_V2` ya no trae esas columnas.
- Hay reglas por universidad metidas en las vistas: `ReporteActividadLMS` divide `NotaFinal / 20` para 41/42/43, usa `StudentId` para 8/25 y una lista fija de `RolLMSId`. Van al catálogo de reglas.
- El archivo local `VistasCubo/vw_LMSCurso.sql` tiene la columna corrupta `CuCuentaIntegracionLMShaInicio` (por un reemplazo masivo). En producción es `CursoLMSFechaInicio`.

---

## 2. Arquitectura objetivo

> **No se crean esquemas nuevos.** Se usan los que ya existen en Synapse (`Shiny`, `Dim`, `Fact`, `Hist`, `ExternalTable`) con las tablas de `EjemploNuevaEstructura/`: `Shiny.CuentaIntegracionLMS`, `Shiny.CuentaUniversidadLMS`, `Shiny.CursoAcademicoLMS`, `Shiny.CursoProfesorLMS`, `Dim.CursoLMS_V2` y `Hist.BrightspaceOrgUnit`.

**Uso de esquemas existentes:**

| Esquema | Significado | Qué va ahí en la reingeniería |
|---|---|---|
| `Shiny` | Tablas de paso, oficiales y procesos manuales | Configuración y mapeo: `CuentaIntegracionLMS`, `CuentaUniversidadLMS` (+`ModeloV2`), `ReglaUniversidadLMS` (catálogo de reglas que se mantiene a mano), `CursoAcademicoLMS`, `CursoProfesorLMS` |
| `Hist` | Histórico de origen | `Hist.BrightspaceOrgUnit` y las Hist incrementales por cuenta |
| `Dim` / `Fact` | Modelo analítico | `Dim.CursoLMS_V2`, `Fact.InscripcionLMS_V2`, etc., y las vistas `vw_` de transición |
| `Temp` | Datos temporales | Intermedios de cada carga (se truncan en cada corrida) |
| `Cons` | Consolidados | Sólo si algún reporte necesita un agregado persistido; no forma parte del flujo base |
| `Wip` | Work in progress | Pruebas y conciliaciones del piloto (comparativos viejo vs. V2). Se limpia al cerrar cada universidad. |

**Decisiones tomadas (2026-12-09):**
- Destino: **Synapse dedicated pool**. El reporte LMS + APM depende del cubo; Fabric queda para después.
- No hay ambiente de desarrollo: se construye en **producción con tablas `_V2`** y se publica con vistas de transición (§3.1).
- **Día cerrado**, sin refresh intradía: una corrida nocturna por plataforma.
- Repositorio propio en la organización `biaplatam`, separado de `AP_DataWarehouse`.
- Piloto con **1 año** de histórico; la carga completa se hace después a mano.
- **Validación contra la fuente cruda (External Tables) y la plataforma**, no contra las tablas actuales: inscripciones por OrgUnitId/CourseId, qué cruzó con APM y qué no, materias en NULL y por qué, calificaciones y encuestas.
- No hay documentación de las reglas por universidad: cada regla descubierta se documenta en `Reglas/` y se vuelve una fila de `Shiny.ReglaUniversidadLMS`. UTB: `Reglas/UTB_41_42_43.md`.
- Se eliminan `Dim.Profesor`, los Foros (`ForoLMS`, `ForoPublicacionLMS`, `ForoNotaLMS`) y `Fact.MensajesLMS`, junto con sus queries y pipelines de carga.

```mermaid
flowchart LR
    subgraph Extraccion["Extracción (ADF) – una vez por Plataforma/Cuenta"]
        A1[Canvas CDP] --> R
        A2[Brightspace BDS<br/>token en Key Vault] --> R
        A3[Moodle - futuro] --> R
    end
    R[(Raw / DataLake<br/>/lms/plataforma/cuenta/fecha)] --> S[Staging<br/>External Tables por cuenta]
    S --> C[Hist / Dim _V2 por cuenta<br/>con CuentaIntegracionLMSId]
    APM[(AP Manager)] --> X
    C --> X[Resolución académica<br/>CursoAcademicoLMS · CursoProfesorLMS · UsuarioLMS↔APM]
    X --> P[Publicación<br/>Facts con UniversidadId resuelto una sola vez]
    P --> BI[Shiny / Power BI]
```

### Principios

1. **El grano de extracción y procesamiento es la cuenta LMS.** UniversidadId se resuelve **una sola vez**, en `Shiny.CursoAcademicoLMS`, y todas las Facts la heredan por `CursoLMSId`. Se acaban las Facts con UniversidadId/MateriaId/Profesor nulos o distintos entre tablas, y las universidades "escondidas" pasan a ser filas explícitas en `Shiny.CuentaUniversidadLMS`.
2. **Sin base de control: la configuración vive en Git.**
   - **Un SP genérico por tabla** (no uno por universidad), parametrizado por `@CuentaIntegracionLMSId`, versionado en `AP_DataWarehouse`.
   - **Las diferencias entre universidades se guardan como reglas en datos**: `Shiny.ReglaUniversidadLMS (CuentaIntegracionLMSId, TipoRegla, Valor, UniversidadId, Prioridad)` con tipos como `CANVAS_SUBACCOUNT`, `BS_ORGUNIT_ANCESTRO`, `PREFIJO_CODIGO_CURSO`, `TERM` o `ROL_PROFESOR`. El SP aplica la regla de mayor prioridad y guarda cuál usó (`ReglaUniversidad`, ya contemplada en `ShinyCursoAcademicoLMS.sql`). Los `CASE ins.universityid WHEN ...` y las variables `@UDLALic`, `@AnahuacMaster`, etc. se convierten en filas de esta tabla.
   - Lo que no se pueda expresar como regla: un **hook opcional por cuenta** (`dbo.usp_Hook_<Tabla>_<Cuenta>`, o en el esquema que ya use el equipo para SPs) que el SP genérico invoca sólo si existe. Es la excepción documentada, no la norma.
   - Las tablas de configuración se despliegan desde Git con un script seed. No se editan a mano en producción.
3. **ADF dirigido por metadatos simple:** un maestro por plataforma con un Lookup a `Shiny.CuentaIntegracionLMS` y un ForEach con paralelismo controlado (batchCount 2–3). Reemplaza los 17 `ppln_or_lms_*`.
4. **Brightspace:** el refresh/access token vive en **Key Vault** y se rota al inicio del maestro. Se reutiliza el proceso actual que identifica y guarda los endpoints disponibles, ligado a `Shiny.CuentaIntegracionLMS`. **Una sola corrida nocturna** después de que D2L publica los BDS diarios, para tener día cerrado. Si negocio necesita intradía, se agrega un refresh ligero sólo de `FactSesion` y `FactInscripcion`.
5. **Hist una sola vez:** las `HistLMS_Brightspace_*` sólo para histórico se cargan una vez (backfill) y luego son incrementales por `Version`/fecha (modelo `HistBrightspaceOrgUnit.sql`). UTB ya opera sin `Courses`, `Sections`, `SectionUsers`, `OrgUnitDescendent` y `CourseTeachers`: si su data está bien, se pueden eliminar en todas las cuentas.
6. **Modelo canónico multi-plataforma:** las mismas Dim/Fact para Canvas, Brightspace y Moodle. Cada plataforma sólo aporta su adaptador External Table → Hist/Dim. Moodle entra como un adaptador más.

### Lineamientos físicos (Synapse dedicated pool)

| Tipo | Distribución | Índice / Partición |
|---|---|---|
| Shiny de mapeo/config / Dims chicas (< 2 GB) | `REPLICATE` | `HEAP`, o CCI si > 60 M filas |
| Facts grandes (Sesión, Tareas, Inscripción) | `HASH(CursoLMSId)` o `HASH(UsuarioLMSId)` según el join dominante | CCI. Particionar por mes **sólo** si cada partición pasa de ~60 M filas. |
| Staging / Hist | `ROUND_ROBIN` | CCI o HEAP |

Llaves: `CuentaIntegracionLMSId + IdOrigen` como llave natural, `BusinessKey` (hash) para el MERGE incremental y miembros "Sin asignar" (-1) en vez de NULL en las Facts publicadas.

---

## 3. Fases

### 3.1 Estrategia de transición en producción (vistas como contrato)

El cubo y los reportes no leen las tablas nuevas directamente: las vistas son el contrato. Por universidad:

| Paso | Acción |
|---|---|
| I | Cargar las tablas `_V2` para la universidad piloto **sin tocar las vistas**. Pruebas de calidad y conciliación contra las tablas actuales. |
| II | Aprobado: la vista hace `UNION ALL` de la tabla actual (universidades no migradas) y la `_V2` (universidades migradas). |
| III | Se migran más universidades: sólo cambia el dato de control, no la vista (ver abajo). |
| IV | Todas migradas: respaldo (`_bak`) de la tabla actual y `RENAME OBJECT` de la `_V2` al nombre original. |
| V | La vista vuelve a su forma original (sin `UNION`). |

**Tres condiciones para que esto funcione:**

1. **Llaves sin choques.** Hoy se enciman: `Dim.CursoLMS` usa IDs del 1,139 al 787,467 y `Dim.CursoLMS_V2` del 1 al 105,346. En un `UNION` el mismo `CursoLMSId` sería dos cursos distintos y el cubo uniría las Facts al curso equivocado. Las `_V2` (Curso, Usuario, Grupo, Tarea…) deben crearse con `IDENTITY` sembrado en un rango propio, p. ej. `IDENTITY(100000000,1)` para Curso y Grupo y un rango arriba de 13,216,983 para Usuario. Así el paso IV no requiere reasignar llaves. Esto implica recrear `Dim.CursoLMS_V2` antes del piloto.
2. **El filtro no se escribe a mano en cada vista.** En vez de `where UniversidadId in (41,42,43)` repetido en ~15 vistas, agregar `ModeloV2 BIT` (o `FechaMigracion`) a `Shiny.CuentaUniversidadLMS` y filtrar con `EXISTS` contra esa tabla. Migrar una universidad es entonces un `UPDATE` de una fila, se revierte igual de fácil y todas las vistas cambian a la vez.
3. **Los reportes por correo también pasan por la transición.** `ReporteActividadLMS`, `ReporteEmblueTareasLMS`, `ReporteTareaLMS` y el SP `Fact.LMSTareasEntregadas` leen las tablas base, no las `vw_`. Para ellos hay que crear vistas de transición internas (p. ej. `Fact.vw_TransicionInscripcionLMS`, en los esquemas existentes) y apuntarlos ahí durante los pasos II–IV.

Además, el leg V2 de cada Fact debe devolver **exactamente las columnas y el grano** de la vista actual: `UniversidadId`, `CicloDiaId`, `MateriaId`, `ProgramaId` y `ProfesorId` resueltos desde `Shiny.CursoAcademicoLMS`. Antes del paso II hay que validar que `CursoLMSId + UniversidadId` sale único: si un curso resuelve a dos universidades, `vw_LMSCurso` duplica la llave y el cubo falla al procesar.

### Fase 0 – Línea base e inventario (en curso)

| # | Tarea | Estado |
|---|---|---|
| 0.1 | Inventario de cuentas → universidades | ✅ Hecho (§1.1). Falta descargar **UIC (5, 21)** y confirmar **CESUN (27)**. |
| 0.2 | Matriz plantilla vs. excepción | ✅ Hecho (§1.2, `Analisis/matriz_variacion.tsv`). Falta la revisión manual de las tablas con 8+ variantes. |
| 0.3 | Línea base de tiempos ADF | ✅ Hecho a nivel orquestador (§1.4). Falta bajar a actividad en USMP y UDLA para ver qué paso domina. |
| 0.4 | **Mapa de consumo**: qué tablas y columnas usan Shiny, Power BI, `ppln_genera_rep_actividades_lms` y Retención | ⏳ Pendiente (requiere al equipo de BI) |
| 0.5 | Perfilado de calidad: % de NULL o inconsistencias de UniversidadId/MateriaId/ProfesorId por Fact y universidad (Synapse) | ⏳ Pendiente |
| 0.6 | Bug `Usuarios_UFT` en `DimProfesor` | ✅ Confirmado (§1.3). Medir impacto en 0.5. |

### Fase 1 – Diseño (2 semanas)

- Modelo canónico de Dim/Fact: grano, llaves y columnas de cada Dim/Fact, partiendo de la lista de columnas consumidas (0.4).
- **Catálogo de reglas** de resolución Universidad / Materia / Programa / Profesor / Ciclo, extraído de las variantes de §1.2 (`--diff` por tabla).
- Cruce UsuarioLMS ↔ APM en cascada con trazabilidad: ID LMS → correo institucional → correo personal → matrícula/SIS ID → nombre + materia. Cada match guarda `ReglaMatch` y `Confianza`. Base: las queries de AP Manager (`programas_materias_leads_correos` ya es 1 sola variante para 9 universidades).
- Convenciones (sobre los esquemas existentes): nombres de SPs y tablas `_V2`, estructura del repo y CI/CD de SQL + ADF.
- Ventanas de carga objetivo: Brightspace nocturno completo; Canvas escalonado o con un solo maestro limitado a 2–3 cuentas en paralelo.

### Fase 2 – Piloto Brightspace: UTB (41 / 42 / 43), 3–4 semanas

Va **primero** porque ya tiene tu reingeniería parcial (comparte la mayoría de las queries entre las 3 universidades y ya opera sin 5 Hist). Es el camino más corto para validar el patrón "1 cuenta → N universidades".
- Token en Key Vault, Hist incremental y SPs genéricos para las tablas plantilla.
- Corrida en paralelo con el flujo actual y conciliación: conteos, sumas y diferencias por llave.
- Meta: < 25 min (hoy ~55 min).

**Patrón de procesos (decidido el 2026-12-09).** Todo vive en el repo `lms-sql-processing`; ver `README.md` y `docs/arquitectura.md`.
- ADF copia la extracción de cada cuenta a tablas de paso comunes en `Temp`. Para Brightspace copia el diferencial del día desde `AP_Staged_Zone`; Curated solo se usa para el backfill.
- `Hist` acumula; `Dim` y `Shiny` se recalculan desde `Hist`.
- Procesos `Esquema.CargaXxx @CuentaIntegracionLMSId`, uno por archivo.
- La configuración de cada cuenta va en tablas: `TimeZoneId`, `Shiny.ReglaUniversidadLMS` y `Shiny.JerarquiaOrgUnitLMS`. Esta última reemplaza los `CASE` por nombre de tipo.

### Fase 3 – Piloto Canvas: USMP (10001 / 10002), 3–4 semanas

El orquestador más lento (~2 h 30 m) y 1 cuenta → 2 universidades con mapeo por `account_id`.
- Misma conciliación en paralelo. Meta: < 1 h.

### Fase 4 – Rollout por plataforma (6–8 semanas)

- Brightspace: UDLA (incluye la 51 escondida) y UNIBE → UPB, ANAHUAC, ULATINA (incluye la 50).
- Canvas: UNAPEC → UVA (incluye 49 y 52), UDEM (incluye 48), UIC, ANAHUAC, PUCMM.
- Por cuenta: alta en config (Git), reglas, corrida en paralelo y conciliación, cutover y apagado del orquestador viejo.

### Fase 5 – Desmantelamiento y Moodle

- Apagar los 17 orquestadores viejos y retirar las dependencias de `apControl` / `apGlobal` (`tb_ProcessingFlows`, `tb_UniversityObjects`…).
- Eliminar las tablas Temp/Hist y las columnas sin consumo.
- Moodle: sólo el adaptador External Table → Hist/Dim.

---

## 4. Siguientes pasos inmediatos (esta semana)

0. [ ] Crear el repositorio propio en `biaplatam` con este proyecto (`EjemploNuevaEstructura/`, `utils/`, plan y, después, los SPs).
0. [ ] Cargar `Shiny.CuentaUniversidadLMS` incluyendo las universidades escondidas: **UVA → 13, 49, 52; UDLA → 19, 24, 51; UDEM → 47, 48; ULATINA → 33, 50**.
0. [ ] Recrear `Dim.CursoLMS_V2` con `IDENTITY` sembrado fuera del rango actual (§3.1) y agregar `ModeloV2` a `Shiny.CuentaUniversidadLMS`.
1. [x] Descargar UIC (5). [ ] Confirmar si CESUN (27) sigue activa.
2. [x] Medir el impacto del bug `Usuarios_UFT` (0 filas Brightspace desde 2022). [ ] Aplicar `Fixes/fix_dimprofesor_brightspace_uft.sql` en la base de control, o desactivar el objeto si BI confirma que nadie usa `Dim.Profesor`.
3. [ ] Perfilado de calidad 0.5 sobre las Facts LMS en Synapse (NULL / -1 / inconsistencias por universidad).
4. [ ] Bajar la línea base a nivel actividad en USMP y UDLA (`list_activity_runs`) para saber si el tiempo se va en Copy, SP o espera.
5. [x] Mapa de consumo a nivel SQL (§1.5). [ ] Confirmar con quien mantiene la app Shiny que no usa `MensajesLMS`, Foros ni `Dim.Profesor`.

## 5. Decisiones abiertas

- ¿AP Manager sigue como fuente del cruce o se incorpora el SIS directo de cada universidad?
- Política de histórico: ¿cuántos ciclos hacia atrás se reprocesan en la nueva estructura?
- Dueño de las reglas: ¿quién da de alta una regla nueva cuando entra una universidad?
