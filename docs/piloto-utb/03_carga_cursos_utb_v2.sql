/* =====================================================================================
   03_carga_cursos_utb_v2.sql
   Piloto UTB (CuentaIntegracionLMSId = 21  ->  UniversidadId 41 UTPG, 42 UTME, 43 UTEC)

   Que hace (correr TODO el script de una vez, en la misma sesion: los bloques 3 y 4 usan las variables
   del inicio y las tablas temporales #OrgUnitUlt / #Ancestros del bloque 2):
     0. Pre-checks
     1. Hist.BrightspaceOrgUnit      <- ExternalTable ..._unidades_de_organizacion_UTB (todas las versiones, 1 vez por cuenta)
     2. Dim.CursoLMS_V2              <- ultima version de cada Course Offering (los 578, incluidos borrados)
     3. Wip.CursoAcademicoLMS_UTB_Resolucion  (CTAS: 1 fila por curso con la regla que resolvio o el motivo de no resolver)
     4. Shiny.CursoAcademicoLMS      <- solo cursos resueltos (universidad + materia + ciclo) dentro de la ventana
     5. Post-checks
     R. Rollback

   Reglas (documentadas en Reglas/UTB_41_42_43.md):
     Universidad / Materia (cascada):
       1. COURSE_KEY_APM : OrgUnitId = grupo_lms en APM  (UTPG->41, UTME->42, UTEC->43). Da universidad y materia.
       2. MATERIA_CLAVE  : prefijo del Code antes del primer "_" sin guiones = Dim.Materia.MateriaClave sin guiones
                           (MateriaInstitucionId in 41,42,43). Desempate: MateriaActiva desc, MateriaId asc.
       Si nada cruza -> SIN_RESOLVER:SIN_APM_NI_CLAVE (el curso queda en Dim.CursoLMS_V2 y en Wip, no en Shiny).
     Ciclo (cascada, se busca en Dim.CicloDia de la universidad resuelta):
       1. SEMESTER       : ancestro Type='Semester' con nombre AAAA-NN
       2. CODIGO_CURSO   : sufijo del Code _AAAANN (ej. AEMP-G01V_202701)
       3. FECHA_INICIO   : fecha de inicio del curso (UTC) dentro de [fechainicioclases, fechafinclases) del ciclo
       Si nada -> SIN_RESOLVER:SIN_CICLO ; si el ciclo no existe en Dim.CicloDia -> SIN_RESOLVER:CICLO_NO_EXISTE

   Decisiones:
     - Hist guarda fechas UTC. Dim.CursoLMS_V2 guarda hora local (igual que hoy Dim.CursoLMS.CursoLMSFechaInicio)
       con Dim.TimeZonePeriod @TimeZoneId. La regla de ciclo por fecha usa UTC (los cursos UTB vienen a 00:00Z;
       convertir a local los movia al dia anterior y al ciclo anterior).
     - Los IDs de Dim.CursoLMS_V2 empiezan en 100,000,000 (script 01), no chocan con Dim.CursoLMS.
       Las vistas actuales cruzan Shiny.CursoAcademicoLMS por CursoLMSId desde las tablas viejas, por lo que
       las filas nuevas NO aparecen en el cubo hasta el cambio de vistas (ModeloV2).
     - ProgramaId y ProfesorId quedan NULL; se resuelven en el script 04 junto con Fact.InscripcionLMS_V2.
     - ActivoAPM = 1 si existe Fact.Materia para (UniversidadId, MateriaId, CicloId). Se re-evalua en el 04
       con inscripciones reales del curso.
     - Ventana: solo se publican en Shiny los cursos cuyo ciclo termina en o despues de @FechaCorte (1 anio).
       Para la carga completa: cambiar @FechaCorte y volver a correr el script (es idempotente).

   Ejecutar en Synapse (dedicated). No usa base de control.
   ===================================================================================== */

DECLARE @Cuenta     INT  = 21;
DECLARE @TimeZoneId INT  = 2;                                   -- mismo valor que usan hoy los procesos de UTB
DECLARE @FechaCorte DATE = DATEADD(YEAR, -1, CAST(GETDATE() AS DATE));

/* =====================================================================================
   0. PRE-CHECKS  (esperado: cuenta 21 -> 41,42,43 ; ModeloV2 = 0 ; V2 vacia para la cuenta)
   ===================================================================================== */
SELECT cu.CuentaIntegracionLMSId, cu.UniversidadId, cu.ModeloV2
FROM Shiny.CuentaUniversidadLMS cu
WHERE cu.CuentaIntegracionLMSId = @Cuenta;

SELECT 'Hist.BrightspaceOrgUnit' tabla, COUNT_BIG(*) filas FROM Hist.BrightspaceOrgUnit WHERE CuentaIntegracionLMSId = @Cuenta
UNION ALL
SELECT 'Dim.CursoLMS_V2', COUNT_BIG(*) FROM Dim.CursoLMS_V2 WHERE CuentaIntegracionLMSId = @Cuenta
UNION ALL
SELECT 'Shiny.CursoAcademicoLMS (V2)', COUNT_BIG(*) FROM Shiny.CursoAcademicoLMS WHERE CursoLMSId >= 100000000;

SELECT MIN(CursoLMSId) min_id, MAX(CursoLMSId) max_id FROM Dim.CursoLMS_V2;   -- si hay filas, min_id >= 100000000


/* =====================================================================================
   1. Hist.BrightspaceOrgUnit  (todas las versiones; idempotente por BusinessKey)
      BusinessKey = <Cuenta>_<OrgUnitId>_<Version>
   ===================================================================================== */
IF OBJECT_ID('tempdb..#OrgUnitSrc') IS NOT NULL DROP TABLE #OrgUnitSrc;
CREATE TABLE #OrgUnitSrc WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
SELECT  @Cuenta                                             AS CuentaIntegracionLMSId,
        CAST(uo.OrgUnitId AS BIGINT)                        AS OrgUnitId,
        CAST(uo.[Version] AS BIGINT)                        AS [Version],
        CAST(uo.Organization AS VARCHAR(100))               AS Organization,
        CAST(uo.[Type] AS VARCHAR(100))                     AS TipoOrgUnit,
        CAST(LTRIM(RTRIM(uo.Name)) AS VARCHAR(1000))        AS Nombre,
        CAST(LTRIM(RTRIM(uo.Code)) AS VARCHAR(100))         AS Codigo,
        CAST(CASE WHEN uo.IsActive  = 'True' THEN 1 ELSE 0 END AS BIT) AS EsActivo,
        CAST(CASE WHEN uo.IsDeleted = 'True' THEN 1 ELSE 0 END AS BIT) AS EsEliminado,
        CAST(TRY_CAST(uo.CreatedDate AS DATETIME2) AS DATETIME2(3)) AS FechaCreacionUTC,
        CAST(TRY_CAST(uo.StartDate   AS DATETIME2) AS DATETIME2(3)) AS FechaInicioUTC,
        CAST(TRY_CAST(uo.EndDate     AS DATETIME2) AS DATETIME2(3)) AS FechaFinUTC,
        CAST(CONCAT(@Cuenta, '_', uo.OrgUnitId, '_', uo.[Version]) AS VARCHAR(150)) AS BusinessKey,
        ROW_NUMBER() OVER (PARTITION BY uo.OrgUnitId, uo.[Version] ORDER BY uo.SourceKey DESC) AS rn
FROM ExternalTable.StagedZone_LMS_Brightspace_unidades_de_organizacion_UTB uo
WHERE uo.OrgUnitId IS NOT NULL AND uo.[Version] IS NOT NULL;

INSERT INTO Hist.BrightspaceOrgUnit
       (CuentaIntegracionLMSId, OrgUnitId, [Version], Organization, TipoOrgUnit, Nombre, Codigo,
        EsActivo, EsEliminado, FechaCreacionUTC, FechaInicioUTC, FechaFinUTC, BusinessKey, CreatedOn, ModifiedOn)
SELECT  s.CuentaIntegracionLMSId, s.OrgUnitId, s.[Version], s.Organization, s.TipoOrgUnit, s.Nombre, s.Codigo,
        s.EsActivo, s.EsEliminado, s.FechaCreacionUTC, s.FechaInicioUTC, s.FechaFinUTC, s.BusinessKey,
        SYSDATETIME(), SYSDATETIME()
FROM #OrgUnitSrc s
WHERE s.rn = 1
  AND NOT EXISTS (SELECT 1 FROM Hist.BrightspaceOrgUnit h
                  WHERE h.CuentaIntegracionLMSId = s.CuentaIntegracionLMSId AND h.BusinessKey = s.BusinessKey);

-- Esperado (2026-12-09): ~2,512 versiones, 1,293 OrgUnits, 578 Course Offering
SELECT TipoOrgUnit, COUNT_BIG(*) versiones, COUNT(DISTINCT OrgUnitId) orgunits
FROM Hist.BrightspaceOrgUnit WHERE CuentaIntegracionLMSId = @Cuenta
GROUP BY TipoOrgUnit ORDER BY 2 DESC;


/* =====================================================================================
   2. Dim.CursoLMS_V2  (1 fila por Course Offering de la cuenta; inserta nuevos y actualiza existentes)
   ===================================================================================== */

-- 2.1 Ultima version de cada OrgUnit de la cuenta
IF OBJECT_ID('tempdb..#OrgUnitUlt') IS NOT NULL DROP TABLE #OrgUnitUlt;
CREATE TABLE #OrgUnitUlt WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
SELECT *
FROM (SELECT h.*, ROW_NUMBER() OVER (PARTITION BY h.OrgUnitId ORDER BY h.[Version] DESC) AS rn
      FROM Hist.BrightspaceOrgUnit h
      WHERE h.CuentaIntegracionLMSId = @Cuenta) x
WHERE x.rn = 1;

-- 2.2 Ancestros de cada curso (periodo + jerarquia). La tabla de descendientes no trae profundidad y un curso
--     puede colgar de varias ramas (plantilla + oferta): se toma MAX(nombre) igual que el proceso actual.
--     Son atributos descriptivos, no participan en la resolucion de universidad/materia.
IF OBJECT_ID('tempdb..#Ancestros') IS NOT NULL DROP TABLE #Ancestros;
CREATE TABLE #Ancestros WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
SELECT  CAST(d.DescendantOrgUnitId AS BIGINT) AS OrgUnitId,
        MAX(CASE WHEN a.TipoOrgUnit = 'Semester' AND a.Nombre LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]' THEN a.OrgUnitId END) AS PeriodoLMSIdOrigen,
        MAX(CASE WHEN a.TipoOrgUnit = 'Semester' AND a.Nombre LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]' THEN a.Nombre END)    AS PeriodoNombre,
        COUNT(DISTINCT CASE WHEN a.TipoOrgUnit = 'Semester' AND a.Nombre LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]' THEN a.Nombre END) AS PeriodosDistintos,
        MAX(CASE WHEN a.TipoOrgUnit = N'Nivel de Formación'  THEN a.Nombre END) AS TipoCarrera,
        MAX(CASE WHEN a.TipoOrgUnit = N'Área que Administra' THEN a.Nombre END) AS Carrera,
        MAX(CASE WHEN a.TipoOrgUnit = N'Unidad Académica'    THEN a.Nombre END) AS Facultad
FROM ExternalTable.StagedZone_LMS_Brightspace_Descendientes_de_la_unidad_de_organizacion_UTB d
JOIN #OrgUnitUlt a
  ON a.OrgUnitId = CAST(d.OrgUnitId AS BIGINT)
 AND a.EsEliminado = 0
WHERE d.OrgUnitId <> d.DescendantOrgUnitId
GROUP BY CAST(d.DescendantOrgUnitId AS BIGINT);

-- 2.3 Fuente de cursos con fechas locales
IF OBJECT_ID('tempdb..#CursoSrc') IS NOT NULL DROP TABLE #CursoSrc;
CREATE TABLE #CursoSrc WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
SELECT  c.CuentaIntegracionLMSId,
        c.OrgUnitId                                                  AS CursoLMSIdOrigen,
        c.Codigo                                                     AS CursoLMSCodigo,
        c.Nombre                                                     AS CursoLMSNombre,
        CAST(DATEADD(HOUR, tzi.Offset, c.FechaInicioUTC)   AS DATETIME2(3)) AS CursoLMSFechaInicio,
        CAST(DATEADD(HOUR, tzf.Offset, c.FechaFinUTC)      AS DATETIME2(3)) AS CursoLMSFechaFin,
        CAST(DATEADD(HOUR, tzc.Offset, c.FechaCreacionUTC) AS DATETIME2(3)) AS CursoLMSFechaCreacion,
        CAST(CASE WHEN c.EsActivo = 1 AND c.EsEliminado = 0 THEN 1 ELSE 0 END AS BIT) AS CursoLMSActivo,
        an.PeriodoLMSIdOrigen,
        CAST(NULL AS BIGINT)                                         AS SubPeriodoLMSIdOrigen,   -- UTB no usa Sub-Periodo
        an.TipoCarrera,
        an.Carrera,
        an.Facultad,
        CAST(NULL AS VARCHAR(1000))                                  AS Escuela,                 -- UTB no tiene tipo Escuela
        CAST(CONCAT(c.CuentaIntegracionLMSId, '_', c.OrgUnitId) AS VARCHAR(32)) AS BusinessKey
FROM #OrgUnitUlt c
LEFT JOIN #Ancestros an ON an.OrgUnitId = c.OrgUnitId
LEFT JOIN Dim.TimeZonePeriod tzi ON tzi.TimeZoneId = @TimeZoneId AND c.FechaInicioUTC   >= tzi.StartDateUTC AND c.FechaInicioUTC   < tzi.EndDateUTC
LEFT JOIN Dim.TimeZonePeriod tzf ON tzf.TimeZoneId = @TimeZoneId AND c.FechaFinUTC      >= tzf.StartDateUTC AND c.FechaFinUTC      < tzf.EndDateUTC
LEFT JOIN Dim.TimeZonePeriod tzc ON tzc.TimeZoneId = @TimeZoneId AND c.FechaCreacionUTC >= tzc.StartDateUTC AND c.FechaCreacionUTC < tzc.EndDateUTC
WHERE c.TipoOrgUnit = 'Course Offering';

-- 2.4 Actualiza cursos que ya existen (re-ejecucion)
UPDATE Dim.CursoLMS_V2
SET    CursoLMSCodigo        = s.CursoLMSCodigo,
       CursoLMSNombre        = s.CursoLMSNombre,
       CursoLMSFechaInicio   = s.CursoLMSFechaInicio,
       CursoLMSFechaFin      = s.CursoLMSFechaFin,
       CursoLMSFechaCreacion = s.CursoLMSFechaCreacion,
       CursoLMSActivo        = s.CursoLMSActivo,
       PeriodoLMSIdOrigen    = s.PeriodoLMSIdOrigen,
       SubPeriodoLMSIdOrigen = s.SubPeriodoLMSIdOrigen,
       TipoCarrera           = s.TipoCarrera,
       Carrera               = s.Carrera,
       Facultad              = s.Facultad,
       Escuela               = s.Escuela,
       ModifiedOn            = GETDATE()
FROM   #CursoSrc s
WHERE  Dim.CursoLMS_V2.CuentaIntegracionLMSId = s.CuentaIntegracionLMSId
  AND  Dim.CursoLMS_V2.CursoLMSIdOrigen       = s.CursoLMSIdOrigen;

-- 2.5 Inserta cursos nuevos (CursoLMSId lo da el IDENTITY desde 100,000,000)
INSERT INTO Dim.CursoLMS_V2
       (CuentaIntegracionLMSId, CursoLMSIdOrigen, CursoLMSCodigo, CursoLMSNombre,
        CursoLMSFechaInicio, CursoLMSFechaFin, CursoLMSFechaCreacion, CursoLMSActivo,
        PeriodoLMSIdOrigen, SubPeriodoLMSIdOrigen, TipoCarrera, Carrera, Facultad, Escuela,
        PipelineId, BusinessKey, CreatedOn, ModifiedOn)
SELECT  s.CuentaIntegracionLMSId, s.CursoLMSIdOrigen, s.CursoLMSCodigo, s.CursoLMSNombre,
        s.CursoLMSFechaInicio, s.CursoLMSFechaFin, s.CursoLMSFechaCreacion, s.CursoLMSActivo,
        s.PeriodoLMSIdOrigen, s.SubPeriodoLMSIdOrigen, s.TipoCarrera, s.Carrera, s.Facultad, s.Escuela,
        NULL, s.BusinessKey, GETDATE(), GETDATE()
FROM #CursoSrc s
WHERE NOT EXISTS (SELECT 1 FROM Dim.CursoLMS_V2 t
                  WHERE t.CuentaIntegracionLMSId = s.CuentaIntegracionLMSId
                    AND t.CursoLMSIdOrigen       = s.CursoLMSIdOrigen);

-- Esperado: 578 cursos, 0 duplicados, min_id >= 100000000
SELECT COUNT_BIG(*) cursos, COUNT(DISTINCT CursoLMSIdOrigen) origen_distintos,
       MIN(CursoLMSId) min_id, MAX(CursoLMSId) max_id,
       SUM(CASE WHEN CursoLMSActivo = 1 THEN 1 ELSE 0 END) activos,
       SUM(CASE WHEN PeriodoLMSIdOrigen IS NOT NULL THEN 1 ELSE 0 END) con_periodo
FROM Dim.CursoLMS_V2 WHERE CuentaIntegracionLMSId = @Cuenta;


/* =====================================================================================
   3. Wip.CursoAcademicoLMS_UTB_Resolucion
      1 fila por curso de la cuenta con lo que resolvio cada regla. Es la base del script de validacion
      y explica por que un curso NO llego a Shiny.
   ===================================================================================== */

-- 3.1 APM: grupo_lms -> universidad + materia (validado: cada grupo_lms tiene 1 sola universidad y 1 sola materia)
IF OBJECT_ID('tempdb..#APM') IS NOT NULL DROP TABLE #APM;
CREATE TABLE #APM WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
SELECT k AS CourseKey, MIN(u) AS UniversidadId, MIN(materia_id) AS MateriaId,
       COUNT(DISTINCT u) AS Universidades, COUNT(DISTINCT materia_id) AS Materias
FROM (
    SELECT CAST(grupo_lms AS VARCHAR(50)) k, 41 u, CAST(materia_id AS BIGINT) materia_id FROM ExternalTable.StagedZone_CRM_APManager_programas_materias_leads_correos_UTPG
    UNION
    SELECT CAST(grupo_lms AS VARCHAR(50)),   42,   CAST(materia_id AS BIGINT)            FROM ExternalTable.StagedZone_CRM_APManager_programas_materias_leads_correos_UTME
    UNION
    SELECT CAST(grupo_lms AS VARCHAR(50)),   43,   CAST(materia_id AS BIGINT)            FROM ExternalTable.StagedZone_CRM_APManager_programas_materias_leads_correos_UTEC
) x
WHERE k IS NOT NULL AND materia_id IS NOT NULL
GROUP BY k;

-- 3.2 Dim.Materia por clave sin guiones (1 candidata por clave+universidad: activa primero, luego MateriaId menor)
IF OBJECT_ID('tempdb..#MateriaClave') IS NOT NULL DROP TABLE #MateriaClave;
CREATE TABLE #MateriaClave WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
SELECT ClaveNorm, MateriaInstitucionId AS UniversidadId, MateriaId, CandidatasMismaUniv
FROM (SELECT REPLACE(m.MateriaClave, '-', '') AS ClaveNorm, m.MateriaInstitucionId, CAST(m.MateriaId AS BIGINT) AS MateriaId,
             COUNT(*) OVER (PARTITION BY REPLACE(m.MateriaClave, '-', ''), m.MateriaInstitucionId) AS CandidatasMismaUniv,
             ROW_NUMBER() OVER (PARTITION BY REPLACE(m.MateriaClave, '-', ''), m.MateriaInstitucionId
                                ORDER BY CASE WHEN m.MateriaActiva = 1 THEN 0 ELSE 1 END, m.MateriaId) AS rn
      FROM Dim.Materia m
      WHERE m.MateriaInstitucionId IN (41, 42, 43) AND m.MateriaClave IS NOT NULL) x
WHERE rn = 1;

-- 3.3 Ciclos APM por universidad
IF OBJECT_ID('tempdb..#Ciclos') IS NOT NULL DROP TABLE #Ciclos;
CREATE TABLE #Ciclos WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
SELECT UniversidadId, CicloId, TRY_CAST(CicloAnio AS INT) AS CicloAnio, TRY_CAST(CicloNumero AS INT) AS CicloNumero,
       CAST(MIN(fechainicioclases) AS DATE) AS InicioClases, CAST(MAX(fechafinclases) AS DATE) AS FinClases
FROM Dim.CicloDia
WHERE UniversidadId IN (41, 42, 43)
GROUP BY UniversidadId, CicloId, TRY_CAST(CicloAnio AS INT), TRY_CAST(CicloNumero AS INT);

-- 3.4 Universidad y materia por curso
IF OBJECT_ID('tempdb..#ResUniv') IS NOT NULL DROP TABLE #ResUniv;
CREATE TABLE #ResUniv WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
SELECT  v.CursoLMSId, v.CursoLMSIdOrigen, v.CursoLMSCodigo, v.CursoLMSNombre, v.CursoLMSActivo,
        h.EsEliminado, h.FechaInicioUTC,
        v.PeriodoLMSIdOrigen, an.PeriodoNombre, an.PeriodosDistintos, v.TipoCarrera,
        REPLACE(LEFT(v.CursoLMSCodigo, CHARINDEX('_', v.CursoLMSCodigo + '_') - 1), '-', '') AS ClaveNorm,
        CASE WHEN CHARINDEX('_', v.CursoLMSCodigo) > 0
              AND SUBSTRING(v.CursoLMSCodigo, CHARINDEX('_', v.CursoLMSCodigo) + 1, 6) LIKE '[0-9][0-9][0-9][0-9][0-9][0-9]'
             THEN SUBSTRING(v.CursoLMSCodigo, CHARINDEX('_', v.CursoLMSCodigo) + 1, 6) END   AS CicloCodigo,   -- AAAANN
        apm.UniversidadId                    AS UniversidadAPM,
        apm.MateriaId                        AS MateriaAPM,
        CASE WHEN apm.CourseKey IS NOT NULL THEN apm.UniversidadId ELSE mc.UniversidadId END AS UniversidadId,
        CASE WHEN apm.CourseKey IS NOT NULL THEN 'COURSE_KEY_APM'
             WHEN mc.UniversidadId IS NOT NULL THEN 'MATERIA_CLAVE' END                  AS ReglaUniversidad,
        mc.UniversidadesClave
FROM Dim.CursoLMS_V2 v
JOIN #OrgUnitUlt h ON h.OrgUnitId = v.CursoLMSIdOrigen
LEFT JOIN #Ancestros an ON an.OrgUnitId = v.CursoLMSIdOrigen
LEFT JOIN #APM apm ON apm.CourseKey = CAST(v.CursoLMSIdOrigen AS VARCHAR(50))
LEFT JOIN (SELECT ClaveNorm, MIN(UniversidadId) AS UniversidadId, COUNT(*) AS UniversidadesClave
           FROM #MateriaClave GROUP BY ClaveNorm) mc
       ON mc.ClaveNorm = REPLACE(LEFT(v.CursoLMSCodigo, CHARINDEX('_', v.CursoLMSCodigo + '_') - 1), '-', '')
      AND mc.UniversidadesClave = 1          -- clave en 2+ universidades: no se adivina
WHERE v.CuentaIntegracionLMSId = @Cuenta;

-- 3.5 Resolucion final (materia + ciclo) -> Wip
IF OBJECT_ID('Wip.CursoAcademicoLMS_UTB_Resolucion') IS NOT NULL DROP TABLE Wip.CursoAcademicoLMS_UTB_Resolucion;
CREATE TABLE Wip.CursoAcademicoLMS_UTB_Resolucion WITH (DISTRIBUTION = REPLICATE, HEAP) AS
SELECT  z.*,
        CASE
          WHEN z.UniversidadId IS NULL                 THEN 'SIN_RESOLVER:SIN_APM_NI_CLAVE'
          WHEN z.MateriaId IS NULL                     THEN 'SIN_RESOLVER:SIN_MATERIA'
          WHEN z.CicloAnio IS NULL                     THEN 'SIN_RESOLVER:SIN_CICLO'
          WHEN z.CicloId IS NULL                       THEN 'SIN_RESOLVER:CICLO_NO_EXISTE'
          WHEN z.FinClases < @FechaCorte               THEN 'FUERA_DE_VENTANA'
          ELSE 'OK'
        END AS Estado,
        @FechaCorte AS FechaCorte,
        GETDATE()   AS CreatedOn
FROM (
    SELECT  r.*,
            COALESCE(r.MateriaAPM, mcu.MateriaId)                                   AS MateriaId,
            CASE WHEN r.MateriaAPM IS NOT NULL THEN 'COURSE_KEY_APM'
                 WHEN mcu.MateriaId IS NOT NULL THEN 'MATERIA_CLAVE' END            AS ReglaMateria,
            mcu.CandidatasMismaUniv                                                 AS MateriasCandidatas,
            cic.CicloAnio, cic.CicloNumero, cic.ReglaCiclo,
            cd.CicloId, cd.InicioClases, cd.FinClases
    FROM #ResUniv r
    LEFT JOIN #MateriaClave mcu ON mcu.ClaveNorm = r.ClaveNorm AND mcu.UniversidadId = r.UniversidadId
    -- ciclo: SEMESTER -> CODIGO_CURSO -> FECHA_INICIO
    LEFT JOIN (
        SELECT r2.CursoLMSId,
               COALESCE(CAST(LEFT(r2.PeriodoNombre, 4) AS INT), CAST(LEFT(r2.CicloCodigo, 4) AS INT), fe.CicloAnio)       AS CicloAnio,
               COALESCE(CAST(RIGHT(r2.PeriodoNombre, 2) AS INT), CAST(RIGHT(r2.CicloCodigo, 2) AS INT), fe.CicloNumero)   AS CicloNumero,
               CASE WHEN r2.PeriodoNombre IS NOT NULL THEN 'SEMESTER'
                    WHEN r2.CicloCodigo  IS NOT NULL THEN 'CODIGO_CURSO'
                    WHEN fe.CicloAnio    IS NOT NULL THEN 'FECHA_INICIO' END                                              AS ReglaCiclo
        FROM #ResUniv r2
        LEFT JOIN #Ciclos fe
               ON fe.UniversidadId = r2.UniversidadId
              AND CAST(r2.FechaInicioUTC AS DATE) >= fe.InicioClases
              AND CAST(r2.FechaInicioUTC AS DATE) <  fe.FinClases
    ) cic ON cic.CursoLMSId = r.CursoLMSId
    LEFT JOIN #Ciclos cd
           ON cd.UniversidadId = r.UniversidadId AND cd.CicloAnio = cic.CicloAnio AND cd.CicloNumero = cic.CicloNumero
) z;

-- Control: la Wip debe tener exactamente 1 fila por curso (si no, revisar #Ciclos con 2 CicloId para el mismo AAAA-NN)
SELECT COUNT_BIG(*) filas, COUNT(DISTINCT CursoLMSId) cursos FROM Wip.CursoAcademicoLMS_UTB_Resolucion;

SELECT Estado, ReglaUniversidad, ReglaMateria, ReglaCiclo, UniversidadId, COUNT_BIG(*) cursos
FROM Wip.CursoAcademicoLMS_UTB_Resolucion
GROUP BY Estado, ReglaUniversidad, ReglaMateria, ReglaCiclo, UniversidadId
ORDER BY Estado, UniversidadId, ReglaUniversidad, ReglaMateria, ReglaCiclo;


/* =====================================================================================
   4. Shiny.CursoAcademicoLMS  (solo Estado = 'OK'; grano CursoLMSId + UniversidadId)
      - Inserta los nuevos.
      - Actualiza los que ya existen si cambio la resolucion (re-ejecucion o carga completa).
   ===================================================================================== */
IF OBJECT_ID('tempdb..#Publicar') IS NOT NULL DROP TABLE #Publicar;
CREATE TABLE #Publicar WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
SELECT  w.CursoLMSId, w.UniversidadId, w.CicloId, w.MateriaId,
        w.ReglaUniversidad, w.ReglaMateria,
        CAST(CASE WHEN fm.MateriaId IS NOT NULL THEN 1 ELSE 0 END AS BIT) AS ActivoAPM
FROM Wip.CursoAcademicoLMS_UTB_Resolucion w
LEFT JOIN (SELECT DISTINCT UniversidadId, MateriaId, CicloId
           FROM Fact.Materia WHERE UniversidadId IN (41, 42, 43)) fm
       ON fm.UniversidadId = w.UniversidadId AND fm.MateriaId = w.MateriaId AND fm.CicloId = w.CicloId
WHERE w.Estado = 'OK';

UPDATE Shiny.CursoAcademicoLMS
SET    CicloId          = p.CicloId,
       MateriaId        = p.MateriaId,
       ReglaUniversidad = p.ReglaUniversidad,
       ReglaMateria     = p.ReglaMateria,
       ActivoAPM        = p.ActivoAPM,
       ModifiedOn       = SYSDATETIME()
FROM   #Publicar p
WHERE  Shiny.CursoAcademicoLMS.CursoLMSId    = p.CursoLMSId
  AND  Shiny.CursoAcademicoLMS.UniversidadId = p.UniversidadId
  AND (   Shiny.CursoAcademicoLMS.CicloId <> p.CicloId
       OR ISNULL(Shiny.CursoAcademicoLMS.MateriaId, -1) <> ISNULL(p.MateriaId, -1)
       OR ISNULL(Shiny.CursoAcademicoLMS.ActivoAPM, 0) <> p.ActivoAPM);

INSERT INTO Shiny.CursoAcademicoLMS
       (CursoLMSId, UniversidadId, CicloId, MateriaId, ProgramaId, ProfesorId,
        ReglaUniversidad, ReglaMateria, ReglaPrograma, ReglaProfesor, CreatedOn, ModifiedOn, ActivoAPM)
SELECT  p.CursoLMSId, p.UniversidadId, p.CicloId, p.MateriaId, NULL, NULL,
        p.ReglaUniversidad, p.ReglaMateria, NULL, NULL, SYSDATETIME(), SYSDATETIME(), p.ActivoAPM
FROM #Publicar p
WHERE NOT EXISTS (SELECT 1 FROM Shiny.CursoAcademicoLMS s
                  WHERE s.CursoLMSId = p.CursoLMSId AND s.UniversidadId = p.UniversidadId);


/* =====================================================================================
   5. POST-CHECKS
   ===================================================================================== */
-- 5.1 Sin duplicados en el grano (esperado 0 filas)
SELECT CursoLMSId, UniversidadId, COUNT(*) n
FROM Shiny.CursoAcademicoLMS WHERE CursoLMSId >= 100000000
GROUP BY CursoLMSId, UniversidadId HAVING COUNT(*) > 1;

-- 5.2 Un curso V2 en una sola universidad (esperado 0 filas)
SELECT CursoLMSId, COUNT(DISTINCT UniversidadId) n
FROM Shiny.CursoAcademicoLMS WHERE CursoLMSId >= 100000000
GROUP BY CursoLMSId HAVING COUNT(DISTINCT UniversidadId) > 1;

-- 5.3 Resumen publicado
SELECT s.UniversidadId, s.ReglaUniversidad, s.ReglaMateria, COUNT_BIG(*) cursos,
       SUM(CASE WHEN s.ActivoAPM = 1 THEN 1 ELSE 0 END) activo_apm
FROM Shiny.CursoAcademicoLMS s
JOIN Dim.CursoLMS_V2 v ON v.CursoLMSId = s.CursoLMSId AND v.CuentaIntegracionLMSId = @Cuenta
GROUP BY s.UniversidadId, s.ReglaUniversidad, s.ReglaMateria
ORDER BY s.UniversidadId;

-- 5.4 El cubo no cambia: estas cuentas deben ser iguales antes y despues del script
SELECT 'vw_LMSInscripcion' vista, COUNT_BIG(*) filas FROM Fact.vw_LMSInscripcion
UNION ALL SELECT 'vw_LMSCurso', COUNT_BIG(*) FROM Dim.vw_LMSCurso;


/* =====================================================================================
   R. ROLLBACK (solo si hay que deshacer; correr en este orden)
   =====================================================================================
DELETE FROM Shiny.CursoAcademicoLMS
WHERE CursoLMSId IN (SELECT CursoLMSId FROM Dim.CursoLMS_V2 WHERE CuentaIntegracionLMSId = 21);

DELETE FROM Dim.CursoLMS_V2 WHERE CuentaIntegracionLMSId = 21;

DELETE FROM Hist.BrightspaceOrgUnit WHERE CuentaIntegracionLMSId = 21;

IF OBJECT_ID('Wip.CursoAcademicoLMS_UTB_Resolucion') IS NOT NULL DROP TABLE Wip.CursoAcademicoLMS_UTB_Resolucion;
-- Nota: DELETE no reinicia el IDENTITY; los nuevos IDs seguiran despues del ultimo usado (sigue >= 100,000,000).
*/
